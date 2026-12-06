// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

private let previewMinHeight: CGFloat = 96
private let previewMaxHeight: CGFloat = 220
private let causeLines = 3

/// "Mumcord closed unexpectedly" on the server list after a crash in an earlier run (FR-5.103,
/// no mockup), as on the desktop and on Android: "Report…" opens the upload sheet, "Dismiss"
/// hides it. Nothing is sent from here.
struct CrashNoticeBanner: View {
    let notice: CrashNotice
    let onReport: (CrashReport) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch notice {
            case .crashed:
                MumcordBanner(
                    text: Strings.crashNoticeText,
                    title: Strings.crashNoticeTitle,
                    icon: MumcordIcons.alert,
                    tone: .warning
                )
            case .sent:
                MumcordBanner(text: Strings.crashNoticeSent, icon: MumcordIcons.check)
            }
            HStack(spacing: MumcordSpace.s2) {
                if case .crashed(let report) = notice {
                    MumcordButton(text: Strings.crashNoticeReport, small: true) { onReport(report) }
                        .accessibilityIdentifier("crash-notice-report")
                }
                MumcordButton(text: Strings.crashNoticeDismiss, style: .ghost, small: true, action: onDismiss)
                    .accessibilityIdentifier("crash-notice-dismiss")
            }
            .padding(.horizontal, MumcordSpace.s4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("crash-notice")
        // The notice appears without the user looking at it, so it is spoken, as Android's
        // polite live region does.
        .onAppear(perform: announce)
        .onChange(of: notice) { _, _ in announce() }
    }

    private func announce() {
        let spoken = switch notice {
        case .crashed: Strings.crashNoticeTitle + " " + Strings.crashNoticeText
        case .sent: Strings.crashNoticeSent
        }
        AccessibilityNotification.Announcement(spoken).post()
    }
}

/// The saved crash reports (FR-5.103, no mockup): when, kind, version and cause of each, "Report
/// crash…" and "Delete", and "Delete all". Reports of the system ending the app are left out
/// (see `shownCrashes`).
struct CrashReportsScreen: View {
    let state: CrashLocal
    let actions: CrashController
    let onBack: () -> Void
    let clock: CrashClock

    var body: some View {
        VStack(spacing: 0) {
            MumcordAppBar(title: Strings.crashReportsTitle, onBack: onBack, backLabel: Strings.crashReportsBack)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Paragraph(Strings.crashReportsInfo)
                        .padding(EdgeInsets(top: 0, leading: MumcordSpace.s4, bottom: MumcordSpace.s2, trailing: MumcordSpace.s4))
                    if let status = state.status {
                        StatusBanner(status: status)
                    }
                    switch state.reports {
                    case .loaded(let reports):
                        ReportList(reports: reports, actions: actions, clock: clock)
                    case .failed:
                        MumcordBanner(text: Strings.crashReportsFailed, icon: MumcordIcons.alert, tone: .danger)
                        MumcordButton(text: Strings.crashReportsRetry, small: true, action: actions.loadReports)
                            .padding(.horizontal, MumcordSpace.s4)
                    case .notRead:
                        // Reading takes a moment at most; an empty page is calmer than a
                        // flashing spinner.
                        EmptyView()
                    }
                }
                .padding(.bottom, MumcordSpace.s4)
            }
        }
        .accessibilityIdentifier("crash-reports")
    }
}

/// What the last action on the list did; spoken, because it appears without the user looking.
private struct StatusBanner: View {
    let status: CrashStatus

    var body: some View {
        let failed = status == .failed
        MumcordBanner(
            text: text,
            icon: failed ? MumcordIcons.alert : MumcordIcons.check,
            tone: failed ? .danger : .info
        )
        .accessibilityIdentifier("crash-status")
        .onAppear { AccessibilityNotification.Announcement(text).post() }
        .onChange(of: status) { _, _ in AccessibilityNotification.Announcement(text).post() }
    }

    private var text: String {
        switch status {
        case .sent: Strings.crashStatusSent
        case .deleted: Strings.crashStatusDeleted
        case .deletedAll: Strings.crashStatusDeletedAll
        case .failed: Strings.crashStatusFailed
        }
    }
}

private struct ReportList: View {
    let reports: [CrashReport]
    let actions: CrashController
    let clock: CrashClock

    var body: some View {
        if reports.isEmpty {
            MumcordList {
                MumcordListRow(
                    title: Strings.crashReportsEmptyTitle,
                    subtitle: Strings.crashReportsEmptyText,
                    icon: MumcordIcons.check
                )
                .wrapping()
            }
            .accessibilityIdentifier("crash-reports-empty")
        } else {
            VStack(spacing: MumcordSpace.s3) {
                ForEach(reports, id: \.id) { report in
                    ReportCard(report: report, actions: actions, clock: clock)
                }
                MumcordButton(
                    text: Strings.crashDeleteAll,
                    style: .danger,
                    icon: MumcordIcons.trash,
                    fullWidth: true,
                    action: actions.askDeleteAll
                )
                .accessibilityIdentifier("crash-delete-all")
                .padding(.horizontal, MumcordSpace.s4)
            }
        }
    }
}

private struct ReportCard: View {
    let report: CrashReport
    let actions: CrashController
    let clock: CrashClock
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let time = clock.format(report.createdMs)
        let details = Strings.crashRowDetails(kindLabel(report.kind), report.version)
        MumcordList {
            MumcordListRow(
                title: time,
                subtitle: report.uploaded ? "\(details) · \(Strings.crashUploaded)" : details,
                icon: MumcordIcons.alert
            )
            .wrapping()
            .accessibilityIdentifier("crash-report-row")
            // The cause comes from the report file: drawn as plain characters.
            ParagraphText(report.cause, style: .caption, color: theme.colors.textSecondary)
                .lineLimit(causeLines)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MumcordSpace.s4)
            HStack(spacing: MumcordSpace.s2) {
                // Every card has the same two buttons; VoiceOver names the report they belong to.
                MumcordButton(text: Strings.crashReport, style: .secondary, small: true) { actions.openUpload(report) }
                    .accessibilityLabel(Strings.crashReportLabel(time))
                    .accessibilityIdentifier("crash-report-upload")
                MumcordButton(
                    text: Strings.crashDelete,
                    style: .ghost,
                    small: true,
                    icon: MumcordIcons.trash
                ) { actions.askDelete(report) }
                    .accessibilityLabel(Strings.crashDeleteLabel(time))
                    .accessibilityIdentifier("crash-report-delete")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: MumcordSpace.s2, leading: MumcordSpace.s4, bottom: MumcordSpace.s3, trailing: MumcordSpace.s4))
        }
    }
}

private func kindLabel(_ kind: CrashKind) -> String {
    switch kind {
    // Both are errors of the app: a panic in its Rust part, an exception or a runtime error in
    // its Swift part.
    case .panic, .foreign: Strings.crashKindPanic
    case .signal: Strings.crashKindNative
    // Not listed on the phones (see `shownCrashes`); named as the desktop names it.
    case .unexpected: Strings.crashKindUnexpected
    }
}

/// The crash sheets over any screen: the upload sheet or the delete question, or nothing.
struct CrashSheetHost: View {
    let state: CrashLocal
    let actions: CrashController
    let clock: CrashClock

    var body: some View {
        if let upload = state.upload {
            CrashUploadSheet(upload: upload, actions: actions, clock: clock)
        } else if let confirm = state.confirm {
            CrashDeleteSheet(confirm: confirm, count: shownCount, actions: actions, clock: clock)
        }
    }

    private var shownCount: Int {
        if case .loaded(let reports) = state.reports { return reports.count }
        return 0
    }
}

/// "Send crash report?" (no mockup), as the desktop and Android ask it: exactly what will be
/// sent, an optional comment, where it goes and what it shares. Sends only on "Send report", and
/// only while the text shown is the text of the comment typed.
private struct CrashUploadSheet: View {
    let upload: CrashUpload
    let actions: CrashController
    let clock: CrashClock
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        SheetOverlay(title: Strings.crashUploadTitle, onDismiss: actions.cancelUpload) {
            ParagraphText("\(clock.format(upload.report.createdMs)) · \(upload.report.id)", style: .caption, color: colors.textMuted)
            ParagraphText(Strings.crashUploadWhat, style: .smallStrong, color: colors.text)
                .accessibilityHidden(true)
            PreviewBox(text: upload.preview ?? "")
            if upload.unreadable {
                ErrorText(text: Strings.crashUploadUnreadable)
            }
            MumcordTextField(
                value: upload.comment,
                onValueChange: actions.changeComment,
                label: Strings.crashUploadComment,
                placeholder: Strings.crashUploadCommentPlaceholder,
                capitalization: .sentences,
                minLines: 3
            )
            .accessibilityIdentifier("crash-upload-comment")
            Paragraph(Strings.crashUploadWhere)
            Paragraph(Strings.crashUploadShared)
            if upload.failed {
                ErrorText(text: Strings.crashUploadFailed)
            }
            MumcordButton(
                text: upload.sending ? Strings.crashUploadSending : Strings.crashUploadSend,
                icon: MumcordIcons.send,
                fullWidth: true,
                action: actions.send
            )
            .disabled(!upload.canSend)
            .accessibilityIdentifier("crash-upload-send")
            MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.cancelUpload)
                .accessibilityIdentifier("crash-upload-cancel")
        }
    }
}

/// The report as it goes out, in a box of its own that scrolls; a report is up to a few hundred
/// lines.
private struct PreviewBox: View {
    let text: String
    @Environment(\.mumcordTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @State private var textHeight: CGFloat = 0

    var body: some View {
        let colors = theme.colors
        let shape = RoundedRectangle(cornerRadius: MumcordRadius.lg)
        ScrollView {
            // The report keeps its line breaks and columns, which a fixed-width font shows as meant.
            Text(verbatim: text)
                .font(.system(size: TextToken.caption.size * scale, design: .monospaced))
                .foregroundStyle(colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MumcordSpace.s3)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
        }
        // As tall as the text between the two limits; a longer report scrolls in the box.
        .frame(height: min(max(textHeight, previewMinHeight), previewMaxHeight))
        .background(colors.bgHover, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(colors.border, lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Strings.crashUploadWhat)
        .accessibilityValue(text)
        .accessibilityIdentifier("crash-upload-preview")
    }
}

private struct ErrorText: View {
    let text: String
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        ParagraphText(text, style: .small, color: theme.colors.danger)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// "Delete crash report?" or "Delete all crash reports?" (no mockup).
private struct CrashDeleteSheet: View {
    let confirm: CrashDelete
    let count: Int
    let actions: CrashController
    let clock: CrashClock

    var body: some View {
        let all = confirm == .all
        SheetOverlay(title: all ? Strings.crashDeleteAllTitle : Strings.crashDeleteTitle, onDismiss: actions.cancelDelete) {
            switch confirm {
            case .all: Paragraph(Strings.crashDeleteAllText(count))
            case .one(let report): Paragraph(Strings.crashDeleteText(clock.format(report.createdMs)))
            }
            MumcordButton(
                text: all ? Strings.crashDeleteAll : Strings.crashDelete,
                style: .danger,
                icon: MumcordIcons.trash,
                fullWidth: true,
                action: actions.confirmDelete
            )
            .accessibilityIdentifier("crash-delete-confirm")
            MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.cancelDelete)
        }
    }
}
