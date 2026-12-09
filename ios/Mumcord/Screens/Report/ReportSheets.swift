// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// The report sheet over any screen (FR-5.143, no mockup): the form, then the preview of exactly
/// what is sent, in the pattern of the crash report sheet, then the report number and the block.
struct ReportSheetHost: View {
    let state: ReportLocal
    let actions: ReportController

    var body: some View {
        switch state.step {
        case .form:
            ReportFormSheet(state: state, actions: actions)
        case .preview(let report, let sending, let error):
            ReportPreviewSheet(report: report, sending: sending, error: error, actions: actions)
        case .sent(let id, let block):
            ReportSentSheet(id: id, name: state.subject.name, block: block, actions: actions)
        }
    }
}

/// Reason, optional comment and email, and where the report goes (FR-29.3).
private struct ReportFormSheet: View {
    let state: ReportLocal
    let actions: ReportController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let subject = state.subject
        // The name is untrusted text and shown as plain characters.
        SheetOverlay(
            title: state.isMessage ? Strings.reportMessageTitle : Strings.reportPersonTitle(subject.name),
            onDismiss: actions.close
        ) {
            if let message = subject.message {
                MumcordReplyQuote(name: subject.name, text: message.text.isEmpty ? Strings.chatImageWord : message.text)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("report-quote")
            }
            ParagraphText(Strings.reportReason, style: .smallStrong, color: colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            MumcordList(horizontalMargin: 0, background: colors.bgHover) {
                ForEach(Array(ReportReason.allCases.enumerated()), id: \.element) { index, reason in
                    let selected = state.reason == reason
                    MumcordListRow(
                        title: reason.title,
                        divider: index > 0,
                        selected: selected,
                        action: { actions.selectReason(reason) },
                        trailing: {
                            if selected {
                                MumcordIcon(icon: MumcordIcons.check, label: nil, tint: colors.accentText, size: MumcordSize.iconSm)
                            }
                        }
                    )
                    .accessibilityIdentifier("report-reason-\(reason.rawValue)")
                }
            }
            MumcordTextField(
                value: state.comment,
                onValueChange: actions.changeComment,
                label: Strings.reportComment,
                hint: Strings.reportCommentCount(state.comment.unicodeScalars.count, AbuseReport.Limit.comment),
                capitalization: .sentences,
                minLines: 3
            )
            .accessibilityIdentifier("report-comment")
            MumcordTextField(
                value: state.email,
                onValueChange: actions.changeEmail,
                label: Strings.reportEmail,
                hint: Strings.reportEmailHint,
                error: state.emailInvalid ? Strings.reportEmailInvalid : nil,
                keyboard: .emailAddress
            )
            .accessibilityIdentifier("report-email")
            MumcordBanner(text: Strings.reportNote, icon: MumcordIcons.info, horizontalMargin: 0)
                .accessibilityIdentifier("report-note")
            MumcordButton(text: Strings.reportReview, fullWidth: true, action: actions.review)
                .disabled(state.reason == nil)
                .accessibilityIdentifier("report-review")
            MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.close)
                .accessibilityIdentifier("report-cancel")
        }
    }
}

/// Exactly what will be sent, one row per field of the report (FR-29.4). Long texts are shown in
/// full; the sheet scrolls.
private struct ReportPreviewSheet: View {
    let report: AbuseReport
    let sending: Bool
    let error: ReportSendError?
    let actions: ReportController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        // While the report is on its way the sheet stays.
        let dismiss: (() -> Void)? = sending ? nil : { actions.close() }
        let sendTitle = sending ? Strings.reportSending : (error == .notSent ? Strings.errorRetry : Strings.reportSend)
        SheetOverlay(title: Strings.reportPreviewTitle, onDismiss: dismiss) {
            Paragraph(Strings.reportPreviewLead)
            MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
                ForEach(Array(reportPreviewRows(report).enumerated()), id: \.offset) { index, row in
                    PreviewRow(row: row, divider: index > 0)
                }
            }
            // A container, so the rows keep their own identifiers instead of taking this one.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("report-preview")
            if let error {
                ReportErrorText(text: error.text)
                    .accessibilityIdentifier("report-error")
            }
            MumcordButton(
                text: sendTitle,
                icon: MumcordIcons.send,
                fullWidth: true,
                action: actions.send
            )
            .disabled(sending)
            .accessibilityIdentifier("report-send")
            MumcordButton(text: Strings.actionBack, style: .secondary, fullWidth: true, action: actions.back)
                .disabled(sending)
                .accessibilityIdentifier("report-back")
        }
    }
}

private struct PreviewRow: View {
    let row: ReportPreviewRow
    let divider: Bool
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        VStack(alignment: .leading, spacing: 2) {
            ParagraphText(row.label, style: .small, color: colors.textMuted)
            // Server and user texts are drawn as plain characters, in full.
            ParagraphText(row.value ?? Strings.reportValueEmpty, style: .body, color: row.value == nil ? colors.textMuted : colors.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s2)
        .overlay(alignment: .top) {
            if divider {
                Rectangle().fill(colors.border).frame(height: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("report-preview-\(row.id)")
    }
}

/// The number of the sent report and the block that followed it (FR-29.5, FR-29.6).
private struct ReportSentSheet: View {
    let id: String
    let name: String
    let block: ReportBlock
    let actions: ReportController

    var body: some View {
        let busy = block == .blocking || block == .undoing
        let dismiss: (() -> Void)? = busy ? nil : { actions.close() }
        SheetOverlay(title: Strings.reportSentTitle, onDismiss: dismiss) {
            MumcordBanner(text: Strings.reportSentNumber(id), icon: MumcordIcons.check, horizontalMargin: 0)
                .accessibilityIdentifier("report-number")
                .onAppear { AccessibilityNotification.Announcement(Strings.reportSentNumber(id)).post() }
            Paragraph(Strings.reportSentAnswer)
            Paragraph(blockText)
                .accessibilityIdentifier("report-block")
            if case .blocked(true) = block {
                MumcordButton(text: Strings.reportUndoBlock, style: .secondary, icon: MumcordIcons.shield, fullWidth: true, action: actions.undoBlock)
                    .accessibilityIdentifier("report-undo-block")
            }
            MumcordButton(text: Strings.actionClose, fullWidth: true, action: actions.close)
                .disabled(busy)
                .accessibilityIdentifier("report-done")
        }
    }

    // The name is untrusted text and shown as plain characters.
    private var blockText: String {
        switch block {
        case .blocking, .undoing: Strings.reportBlocking(name)
        case .blocked: Strings.reportBlocked(name)
        case .unblocked: Strings.reportUnblocked(name)
        case .notBlocked: Strings.reportNotBlocked(name)
        }
    }
}

private struct ReportErrorText: View {
    let text: String
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        ParagraphText(text, style: .small, color: theme.colors.danger)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// One row of the preview: a field of the report with its value, nil for `null`.
struct ReportPreviewRow: Equatable {
    /// Names the field for UI tests, as the report service names it.
    let id: String
    let label: String
    let value: String?
}

/// The rows of the preview, in the order of the report's fields.
func reportPreviewRows(_ report: AbuseReport) -> [ReportPreviewRow] {
    let yesNo = { (value: Bool) in value ? Strings.reportValueYes : Strings.reportValueNo }
    var rows = [
        ReportPreviewRow(id: "reason", label: Strings.reportFieldReason, value: report.reason.title),
        ReportPreviewRow(id: "comment", label: Strings.reportFieldComment, value: report.comment),
        ReportPreviewRow(id: "email", label: Strings.reportFieldEmail, value: report.email),
        ReportPreviewRow(id: "server", label: Strings.reportFieldServer, value: "\(report.server.host):\(report.server.port)"),
        ReportPreviewRow(id: "server-name", label: Strings.reportFieldServerName, value: report.server.name),
        ReportPreviewRow(id: "channel", label: Strings.reportFieldChannel, value: report.channel),
        ReportPreviewRow(id: "person", label: Strings.reportFieldPerson, value: report.target.name),
        ReportPreviewRow(id: "cert-hash", label: Strings.reportFieldCertHash, value: report.target.certHash),
        ReportPreviewRow(id: "registered", label: Strings.reportFieldRegistered, value: yesNo(report.target.registered)),
        ReportPreviewRow(id: "person-comment", label: Strings.reportFieldPersonComment, value: report.target.comment),
    ]
    if let message = report.message {
        rows += [
            ReportPreviewRow(id: "message", label: Strings.reportFieldMessage, value: message.text),
            ReportPreviewRow(id: "sent-at", label: Strings.reportFieldSentAt, value: message.sentAt),
            ReportPreviewRow(
                id: "chat",
                label: Strings.reportFieldChat,
                value: message.chat == .channel ? Strings.reportChatChannel : Strings.reportChatPrivate
            ),
        ]
    }
    rows += [
        ReportPreviewRow(id: "truncated", label: Strings.reportFieldTruncated, value: yesNo(report.truncated)),
        ReportPreviewRow(id: "app", label: Strings.reportFieldApp, value: "\(report.client.app) \(report.client.version)"),
        ReportPreviewRow(
            id: "platform",
            label: Strings.reportFieldPlatform,
            value: ([report.client.platform] + [report.client.osVersion].compactMap { $0 }).joined(separator: " ")
        ),
    ]
    return rows
}

extension ReportReason {
    var title: String {
        switch self {
        case .spam: Strings.reportReasonSpam
        case .harassment: Strings.reportReasonHarassment
        case .hate: Strings.reportReasonHate
        case .sexual: Strings.reportReasonSexual
        case .violence: Strings.reportReasonViolence
        case .other: Strings.reportReasonOther
        }
    }
}

extension ReportSendError {
    var text: String {
        switch self {
        case .rateLimited: Strings.reportRateLimited
        case .notSent: Strings.reportNotSent
        case .refused: Strings.reportRefused
        case .tooLarge: Strings.reportTooLarge
        }
    }
}
