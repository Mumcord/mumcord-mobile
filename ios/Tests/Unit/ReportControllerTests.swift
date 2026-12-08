// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import XCTest
@testable import Mumcord

private struct NoPreview: Error {}

/// Records every report it is given and answers in the order of `answers`.
private actor RecordingSender: AbuseReportSender {
    private var answers: [ReportOutcome]
    private(set) var bodies: [Data] = []

    init(_ answers: [ReportOutcome]) {
        self.answers = answers
    }

    func send(_ body: Data) async -> ReportOutcome {
        bodies.append(body)
        return answers.count > 1 ? answers.removeFirst() : answers.first ?? .notSent
    }
}

/// Reporting a person or a message (FR-5.142 … FR-5.144, Spec 29 AC-29.1 … AC-29.4) through the
/// controller, against the fake engine with the real session and chat stores.
@MainActor
final class ReportControllerTests: XCTestCase {
    private let box = EngineBox()
    private var clock = Date(timeIntervalSince1970: 1_796_723_892)

    private struct Connected {
        let store: SessionStore
        let controller: ReportController
        let sender: RecordingSender
    }

    /// Connected to the mockup server as Lea in the Lobby.
    private func makeConnected(_ answers: [ReportOutcome] = [.sent(id: "7KQ2XD")]) async -> Connected {
        let store = makeStore(box, server: mockupServer(), servers: [savedServer(1, "Nordlicht")])
        let chats = ChatStore(session: store)
        let sender = RecordingSender(answers)
        let controller = ReportController(
            store: store,
            chats: chats,
            sender: sender,
            client: ReportClient(version: "0.2.0", osVersion: "18.2"),
            now: { [unowned self] in clock }
        )
        await store.loadServers()
        await store.connectServer(1, password: nil, channelPath: [])
        await assertEventually { store.state.showsServer && store.state.server != nil }
        return Connected(store: store, controller: controller, sender: sender)
    }

    private func previewed(_ controller: ReportController) throws -> AbuseReport {
        guard case .preview(let report, _, _)? = controller.local?.step else { throw NoPreview() }
        return report
    }

    func testAPersonReportSendsThePreviewedReportShowsTheNumberAndBlocks() async throws {
        let connected = await makeConnected()
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        XCTAssertEqual(controller.local?.subject.name, "Ben")
        // Nothing can be reviewed without a reason.
        controller.review()
        XCTAssertEqual(controller.local?.step, .form)
        controller.selectReason(.harassment)
        controller.changeComment("Shouts at everyone.")
        controller.review()
        let report = try previewed(controller)
        XCTAssertNil(report.message)
        XCTAssertEqual(report.target.name, "Ben")
        XCTAssertEqual(report.target.certHash, String(repeating: "02", count: 20))
        XCTAssertTrue(report.target.registered)
        XCTAssertEqual(report.channel, "Lobby")
        XCTAssertEqual(report.server, AbuseReport.Server(host: "nordlicht.example", port: 64738, name: "Nordlicht"))
        XCTAssertEqual(report.comment, "Shouts at everyone.")
        XCTAssertNil(report.email)
        // Nothing has left the phone before "Send report".
        let before = await connected.sender.bodies
        XCTAssertTrue(before.isEmpty)

        controller.send()
        await assertEventually { controller.local?.step == .sent(id: "7KQ2XD", block: .blocked(undoable: true)) }
        let bodies = await connected.sender.bodies
        XCTAssertEqual(bodies, [try report.body()])
        // Nothing about the reporter: not Lea's name, not her login.
        let text = String(decoding: bodies[0], as: UTF8.self)
        XCTAssertFalse(text.contains("Lea"))
        XCTAssertFalse(text.contains("\"Me\""))
        let engine = box.engine
        XCTAssertEqual(engine.blocked.map(\.session), [Mockup.ben])

        controller.undoBlock()
        await assertEventually { controller.local?.step == .sent(id: "7KQ2XD", block: .unblocked) }
        XCTAssertTrue(engine.blocked.isEmpty)
        controller.close()
        XCTAssertNil(controller.local)
    }

    func testAChannelMessageReportCarriesTheMessageAndItsAuthor() async throws {
        let connected = await makeConnected()
        let controller = connected.controller
        let message = chatMessage(
            id: "m7",
            chat: .channel(channelId: Mockup.lobby),
            senderName: "Anna",
            senderSession: 1,
            sentAtMs: 1_796_723_892_000,
            content: messageContent(blocks: [.paragraph(spans: [Span(
                text: "Buy now",
                bold: false, italic: false, underline: false, strikethrough: false, code: false, link: nil, mention: false
            )])])
        )
        XCTAssertTrue(controller.canReport(message))
        controller.openMessage(message)
        controller.selectReason(.spam)
        controller.review()
        let report = try previewed(controller)
        XCTAssertEqual(report.message, AbuseReport.Message(text: "Buy now", sentAt: "2026-12-08T09:58:12Z", chat: .channel))
        XCTAssertEqual(report.target.name, "Anna")
        XCTAssertEqual(report.target.certHash, String(repeating: "01", count: 20))
        XCTAssertEqual(report.channel, "Lobby")
        controller.send()
        await assertEventually { controller.local?.step == .sent(id: "7KQ2XD", block: .blocked(undoable: true)) }
    }

    func testAPrivateMessageNamesThePrivateChatAndThePersonsChannel() async throws {
        let connected = await makeConnected()
        let controller = connected.controller
        controller.openMessage(chatMessage(chat: .session(session: Mockup.mira), senderName: "Mira", senderSession: Mockup.mira))
        controller.selectReason(.other)
        controller.review()
        let report = try previewed(controller)
        XCTAssertEqual(report.message?.chat, .private)
        XCTAssertEqual(report.channel, "Gaming")
    }

    func testOwnEntriesAndOwnOrDeletedMessagesAreNotReported() async {
        let connected = await makeConnected()
        let controller = connected.controller
        controller.openPerson(Mockup.lea)
        XCTAssertNil(controller.local)
        XCTAssertFalse(controller.canReport(chatMessage(senderName: "Lea", own: true)))
        var deleted = chatMessage(senderName: "Anna")
        deleted.deleted = true
        XCTAssertFalse(controller.canReport(deleted))
        controller.openMessage(deleted)
        XCTAssertNil(controller.local)
    }

    func testAnInvalidEmailKeepsTheFormOpen() async {
        let connected = await makeConnected()
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        controller.selectReason(.spam)
        controller.changeEmail("me@example")
        controller.review()
        XCTAssertEqual(controller.local?.step, .form)
        XCTAssertEqual(controller.local?.emailInvalid, true)
        controller.changeEmail("me@example.org")
        XCTAssertEqual(controller.local?.emailInvalid, false)
        controller.review()
        guard case .preview(let report, _, _)? = controller.local?.step else { return XCTFail("no preview") }
        XCTAssertEqual(report.email, "me@example.org")
    }

    func testTheCommentStopsAtItsLimit() async {
        let connected = await makeConnected()
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        controller.changeComment(String(repeating: "x", count: 700))
        XCTAssertEqual(controller.local?.comment.count, 500)
    }

    func testTooManyReportsSaySoAndSendNothingUntilTheServiceWaitIsOver() async throws {
        let connected = await makeConnected([.rateLimited(retryAfter: 60), .sent(id: "7KQ2XD")])
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        controller.selectReason(.spam)
        controller.review()
        let report = try previewed(controller)
        controller.send()
        await assertEventually { controller.local?.step == .preview(report, sending: false, error: .rateLimited) }
        XCTAssertTrue(box.engine.blocked.isEmpty)
        // Within the wait nothing goes out.
        controller.send()
        XCTAssertEqual(controller.local?.step, .preview(report, sending: false, error: .rateLimited))
        let count = await connected.sender.bodies.count
        XCTAssertEqual(count, 1)
        clock = clock.addingTimeInterval(61)
        controller.send()
        await assertEventually { controller.local?.step == .sent(id: "7KQ2XD", block: .blocked(undoable: true)) }
    }

    func testAReportThatWasNotSentIsSentAgainOnlyOnTryAgain() async throws {
        let connected = await makeConnected([.notSent, .sent(id: "7KQ2XD")])
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        controller.selectReason(.spam)
        controller.review()
        let report = try previewed(controller)
        controller.send()
        await assertEventually { controller.local?.step == .preview(report, sending: false, error: .notSent) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        let count = await connected.sender.bodies.count
        XCTAssertEqual(count, 1)
        controller.send()
        await assertEventually { controller.local?.step == .sent(id: "7KQ2XD", block: .blocked(undoable: true)) }
    }

    func testRefusedAndTooLargeReportsSaySo() async throws {
        let connected = await makeConnected([.refused, .tooLarge])
        let controller = connected.controller
        controller.openPerson(Mockup.ben)
        controller.selectReason(.spam)
        controller.review()
        let report = try previewed(controller)
        controller.send()
        await assertEventually { controller.local?.step == .preview(report, sending: false, error: .refused) }
        controller.send()
        await assertEventually { controller.local?.step == .preview(report, sending: false, error: .tooLarge) }
        controller.back()
        XCTAssertEqual(controller.local?.step, .form)
    }

    func testFiveReportsInTenMinutesAreTheAppsOwnLimit() async throws {
        let connected = await makeConnected()
        let controller = connected.controller
        for _ in 0..<5 {
            controller.openPerson(Mockup.ben)
            controller.selectReason(.spam)
            controller.review()
            controller.send()
            await assertEventually {
                if case .sent? = controller.local?.step { true } else { false }
            }
            await assertEventually {
                if case .sent(_, let block)? = controller.local?.step { block != .blocking } else { false }
            }
            controller.close()
        }
        controller.openPerson(Mockup.ben)
        controller.selectReason(.spam)
        controller.review()
        let report = try previewed(controller)
        controller.send()
        XCTAssertEqual(controller.local?.step, .preview(report, sending: false, error: .rateLimited))
        let count = await connected.sender.bodies.count
        XCTAssertEqual(count, 5)
    }

    func testWithoutASenderNothingIsOffered() async {
        let store = makeStore(box, server: mockupServer())
        let controller = ReportController(
            store: store,
            chats: ChatStore(session: store),
            sender: nil,
            client: ReportClient(version: "0.2.0", osVersion: nil)
        )
        XCTAssertFalse(controller.available)
        XCTAssertFalse(controller.canReport(chatMessage(senderName: "Anna")))
    }
}
