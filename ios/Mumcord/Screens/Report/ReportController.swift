// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import Observation

/// The open report sheet (Spec 29, FR-5.142 … FR-5.144): the form, the preview of exactly what
/// is sent, and what happened after "Send report".
struct ReportLocal: Equatable {
    var subject: ReportSubject
    var reason: ReportReason?
    var comment = ""
    var email = ""
    /// The email was checked and is not of the form `x@y.z`.
    var emailInvalid = false
    var step = ReportStep.form

    var isMessage: Bool { subject.message != nil }
}

enum ReportStep: Equatable {
    case form
    /// The report as it will be sent; `sending` while it is on its way.
    case preview(AbuseReport, sending: Bool, error: ReportSendError?)
    case sent(id: String, block: ReportBlock)
}

enum ReportSendError: Equatable {
    /// `429`, or the app's own limit: "Too many reports, try again later".
    case rateLimited
    /// No connection or no usable answer: "Try again".
    case notSent
    /// `400`: the service did not take the report.
    case refused
    /// `413`: the report is too large.
    case tooLarge
}

/// The block that follows a sent report (FR-29.6).
enum ReportBlock: Equatable {
    case blocking
    /// `undoable` is false when the person was blocked already before the report.
    case blocked(undoable: Bool)
    case undoing
    case unblocked
    /// The person is not on the server any more, or the block failed: they are not blocked.
    case notBlocked
}

/// Reports a person or a message to the Mumcord team. Nothing leaves the phone before "Send
/// report" in the preview, and then only the report the preview shows. The app keeps no list of
/// reports and queues nothing (FR-29.5, FR-29.7).
@MainActor
@Observable
final class ReportController {
    private(set) var local: ReportLocal?

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let chats: ChatStore
    @ObservationIgnored private let sender: AbuseReportSender?
    @ObservationIgnored private let client: ReportClient
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var limiter = ReportLimiter()
    @ObservationIgnored private var commentTask: Task<Void, Never>?

    /// Without a `sender` (no report address in the build) the app offers no "Report".
    init(
        store: SessionStore,
        chats: ChatStore,
        sender: AbuseReportSender?,
        client: ReportClient,
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.chats = chats
        self.sender = sender
        self.client = client
        self.now = now
    }

    var available: Bool { sender != nil }

    /// Whether "Report" is offered for this message: not for own or deleted messages (FR-29.1).
    func canReport(_ message: ChatMessage) -> Bool {
        available && !message.own && !message.deleted
    }

    /// Opens the report of a person on the connected server; not for the user's own entry.
    func openPerson(_ session: UInt32) {
        guard available, let server = store.state.server, session != server.selfSession,
              let person = server.people[session]
        else { return }
        open(ReportSubject(
            session: session,
            name: person.name,
            certHash: person.certHash,
            registered: person.registered,
            channel: server.channels[person.channelId]?.name
        ))
    }

    /// Opens the report of a message of someone else, in a channel or a private chat.
    func openMessage(_ message: ChatMessage) {
        guard canReport(message) else { return }
        let server = store.state.server
        // Messages from the history name no session; the author may still be on the server.
        let session = message.senderSession
            ?? message.senderCertHash.flatMap { hash in server?.people.values.first { $0.certHash == hash }?.session }
        let person = session.flatMap { server?.people[$0] }
        let chat: ReportChat
        let channel: String?
        if case .channel(let channelId) = message.chat {
            chat = .channel
            channel = server?.channels[channelId]?.name
        } else {
            chat = .private
            channel = person.flatMap { server?.channels[$0.channelId]?.name }
        }
        open(ReportSubject(
            session: person?.session,
            name: message.senderName,
            certHash: message.senderCertHash ?? person?.certHash,
            registered: person?.registered ?? false,
            channel: channel,
            message: ReportedMessage(text: reportText(message.content), sentAtMs: message.sentAtMs, chat: chat)
        ))
    }

    func selectReason(_ reason: ReportReason) {
        local?.reason = reason
    }

    func changeComment(_ comment: String) {
        // The counter stops at the limit; a longer paste is cut at a whole character.
        local?.comment = cutWithoutMark(comment, AbuseReport.Limit.comment)
    }

    func changeEmail(_ email: String) {
        local?.email = email
        if local?.emailInvalid == true, reportEmailValid(email) { local?.emailInvalid = false }
    }

    /// "Review report": the preview of exactly what will be sent.
    func review() {
        guard var report = local, case .form = report.step, let reason = report.reason else { return }
        guard reportEmailValid(report.email) else {
            report.emailInvalid = true
            local = report
            return
        }
        guard let server = reportServer() else { return }
        commentTask?.cancel()
        report.step = .preview(
            AbuseReport.make(
                reason: reason,
                comment: report.comment,
                email: report.email,
                subject: report.subject,
                server: server,
                client: client
            ),
            sending: false,
            error: nil
        )
        local = report
    }

    /// "Back": from the preview to the form, which keeps what was typed.
    func back() {
        guard case .preview(_, false, _) = local?.step else { return }
        local?.step = .form
    }

    /// "Send report": sends the report the preview shows. Nothing is sent again by itself.
    func send() {
        guard let sender, case .preview(let report, false, _) = local?.step else { return }
        let time = now()
        guard limiter.allows(at: time) else {
            local?.step = .preview(report, sending: false, error: .rateLimited)
            return
        }
        let body: Data
        do {
            body = try report.body()
        } catch {
            AppLog.write("abuse report could not be encoded: \(type(of: error))")
            local?.step = .preview(report, sending: false, error: .refused)
            return
        }
        local?.step = .preview(report, sending: true, error: nil)
        Task {
            let outcome = await sender.send(body)
            guard case .preview(let shown, true, _) = local?.step, shown == report else { return }
            switch outcome {
            case .sent(let id):
                limiter.record(at: now())
                local?.step = .sent(id: id, block: .blocking)
                await block()
            case .rateLimited(let retryAfter):
                limiter.rateLimited(at: now(), retryAfter: retryAfter)
                local?.step = .preview(report, sending: false, error: .rateLimited)
            case .refused:
                local?.step = .preview(report, sending: false, error: .refused)
            case .tooLarge:
                local?.step = .preview(report, sending: false, error: .tooLarge)
            case .notSent:
                local?.step = .preview(report, sending: false, error: .notSent)
            }
        }
    }

    /// "Undo block" after a sent report.
    func undoBlock() {
        guard case .sent(let id, .blocked(true)) = local?.step, let session = local?.subject.session else { return }
        local?.step = .sent(id: id, block: .undoing)
        Task {
            var lifted = false
            if case .ok(let blocked) = await chats.readBlocked() {
                lifted = true
                for entry in blocked where entry.session == session {
                    if case .failed = await chats.unblock(entry.id) { lifted = false }
                }
            }
            await chats.readBlocked()
            guard case .sent(id, .undoing) = local?.step else { return }
            if !lifted { store.reportFailure() }
            local?.step = .sent(id: id, block: lifted ? .unblocked : .blocked(undoable: true))
        }
    }

    func close() {
        if case .preview(_, true, _) = local?.step { return }
        commentTask?.cancel()
        local = nil
    }

    private func open(_ subject: ReportSubject) {
        commentTask?.cancel()
        local = ReportLocal(subject: subject)
        guard let session = subject.session else { return }
        // The person's comment is part of the report; it is asked for while the form is open.
        commentTask = Task { [store] in
            guard case .ok(let profile) = await store.call("person profile", { try await $0.personProfile(session: session) }),
                  !Task.isCancelled,
                  local?.subject == subject
            else { return }
            local?.subject.comment = profile.commentText
        }
    }

    /// Blocks the reported person with the existing block (FR-29.6).
    private func block() async {
        guard case .sent(let id, _) = local?.step else { return }
        guard let session = local?.subject.session, let person = store.state.server?.people[session] else {
            local?.step = .sent(id: id, block: .notBlocked)
            return
        }
        if person.blocked {
            local?.step = .sent(id: id, block: .blocked(undoable: false))
            return
        }
        let outcome = await chats.block(session)
        await chats.readBlocked()
        guard case .sent(id, .blocking) = local?.step else { return }
        if case .failed = outcome {
            local?.step = .sent(id: id, block: .notBlocked)
        } else {
            local?.step = .sent(id: id, block: .blocked(undoable: true))
        }
    }

    private func reportServer() -> ReportServer? {
        let state = store.state
        guard let saved = state.servers.first(where: { $0.id == state.activeServerId }) else { return nil }
        return ReportServer(host: saved.address, port: Int(saved.port), name: saved.name)
    }
}

/// The text of a message as a report carries it: its paragraphs, quotes and code on their own
/// lines, the address after a link whose text does not name it, and "[image]" for a picture
/// sent inside it.
func reportText(_ content: MessageContent) -> String {
    content.blocks.map { block -> String in
        switch block {
        case .paragraph(let spans):
            spanText(spans)
        case .quote(let spans):
            spanText(spans).split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        case .code(let text):
            text
        case .image(.embedded):
            reportImageWord
        case .image(.remote(let link)):
            link.url
        }
    }
    .joined(separator: "\n")
}

private func spanText(_ spans: [Span]) -> String {
    spans.map { span in
        guard let link = span.link, span.text != link.url else { return span.text }
        return span.text + " (" + link.url + ")"
    }
    .joined()
}

/// `text` cut to at most `limit` code points at the end of a whole character, without a mark.
private func cutWithoutMark(_ text: String, _ limit: Int) -> String {
    if text.unicodeScalars.count <= limit { return text }
    var kept = ""
    var count = 0
    for character in text {
        count += character.unicodeScalars.count
        if count > limit { break }
        kept.append(character)
    }
    return kept
}
