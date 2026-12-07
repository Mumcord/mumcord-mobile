// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI
import UIKit

/// A size as the system writes file sizes ("48.2 MB").
func fileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

extension FileSharingUnavailable {
    /// The desktop's reasons why files cannot be shared on a server (FR-7.9).
    var text: String {
        switch self {
        case .noRelay: Strings.filesNoRelay
        case .relayNoFiles: Strings.filesRelayNoFiles
        case .noCertificate: Strings.filesNoCertificate
        case .peerToPeerOff: Strings.filesP2pOff
        case .peerToPeerDirectOnly: Strings.filesP2pDirectOnly
        }
    }
}

private extension FileDownloadBlock {
    var text: String? {
        switch self {
        case .own: nil
        case .unavailable(let reason): reason.text
        case .receiveOff: Strings.fileReceiveOff
        case .tooLarge(let limit): Strings.fileOverLimit(fileSize(Int64(limit)))
        case .anotherDownload: Strings.fileAnotherDownload
        }
    }
}

private extension FileFailure {
    func text(_ sender: String) -> String {
        switch self {
        case .noAnswer: Strings.fileFailNoAnswer(sender)
        case .busy: Strings.fileFailBusy(sender)
        case .relayConnect(let problem):
            switch problem {
            case .registeredOnly: Strings.fileFailRelayRegistered
            case .busy: Strings.fileFailRelayBusy
            case .peerCannotRelay: Strings.fileFailRelayPeer
            case .refused: Strings.fileFailRelayRefused
            case .notReachable, nil: Strings.fileFailRelayUnreachable
            }
        case .stalled: Strings.fileFailStalled
        case .connectionLost: Strings.fileFailConnection
        case .noSpace: Strings.fileFailSpace
        // The system's text says nothing to a person; the plain words do.
        case .writeFailed: Strings.fileFailWrite
        }
    }
}

private func percentOf(_ part: UInt64, _ whole: UInt64) -> Int {
    whole == 0 ? 100 : Int(min(100, part * 100 / whole))
}

extension FileCard {
    /// The line under a received card's name: what it is doing, or why it cannot be downloaded.
    var receivedStatus: String {
        switch state {
        case .available: downloadBlock?.text ?? Strings.fileAvailableWhile(senderName)
        case .unavailable(let reason):
            switch reason {
            case .senderOffline: Strings.fileSenderOffline(senderName)
            case .ended: Strings.fileSharingEnded
            case .expired: Strings.fileExpired
            }
        case .requested: Strings.fileRequested(senderName)
        case .queued(let position): Strings.fileQueued(Int(position))
        case .downloading(let received, let bytesPerSec):
            downloadingText(received: received, bytesPerSec: bytesPerSec)
        case .checking: Strings.fileChecking
        case .done: Strings.fileDone
        case .mismatch: Strings.fileMismatch
        case .failed(let reason): Strings.fileFailed(reason.text(senderName))
        case .cancelled: Strings.fileCancelled
        }
    }

    private func downloadingText(received: UInt64, bytesPerSec: UInt64) -> String {
        let progress = Strings.fileProgress(percentOf(received, size), fileSize(Int64(received)), fileSize(Int64(size)))
        guard bytesPerSec > 0 else { return progress }
        let secondsLeft = Int((size - min(received, size)) / bytesPerSec)
        return Strings.fileSpeed(progress, fileSize(Int64(bytesPerSec)), secondsLeft)
    }

    /// The line of an own card: lifetime, downloads, the running transfer and who waits (FR-7.16).
    func ownStatus(nowMs: Int64) -> String {
        guard let share else { return "" }
        guard share.active else {
            return share.endReason == .fileChanged ? Strings.fileChangedOnDisk : Strings.fileSharingEnded
        }
        let minutes = Int((Double(max(0, expiresAtMs - nowMs)) / 60_000).rounded(.up))
        var parts = [minutes >= 60 ? Strings.fileExpiresHours(minutes / 60) : Strings.fileExpiresMinutes(minutes)]
        if !share.downloadedBy.isEmpty { parts.append(Strings.fileDownloadedCount(share.downloadedBy.count)) }
        if let name = share.sendingTo { parts.append(Strings.fileSendingTo(name, Int(share.sendingPercent))) }
        if share.waiting > 0 { parts.append(Strings.fileWaiting(Int(share.waiting))) }
        return parts.joined(separator: " · ")
    }

    func status(nowMs: Int64) -> String {
        own ? ownStatus(nowMs: nowMs) : receivedStatus
    }

    /// The card as a screen reader says it; the names in it are untrusted and only spoken.
    func spokenText(nowMs: Int64) -> String {
        Strings.fileCardLabel(name, fileSize(Int64(size)), senderName, status(nowMs: nowMs))
    }
}

/// A shared file in the chat (FR-5.112, FR-5.113, the desktop's mockups 2 … 5): type, name,
/// size, the short checksum with Copy, the state, and the action that fits it. The sender's own
/// card shows the share instead, with "Stop sharing" (FR-7.16).
struct FileCardView: View {
    let card: FileCard
    let actions: ChatController
    var nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let shape = RoundedRectangle(cornerRadius: MumcordRadius.md)
        let problem: Bool = {
            switch card.state {
            case .mismatch, .failed: true
            default: false
            }
        }()
        VStack(alignment: .leading, spacing: MumcordSpace.s1) {
            HStack(spacing: MumcordSpace.s3) {
                MumcordIcon(icon: MumcordIcons.paperclip, label: nil, tint: colors.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(colors.bgHover, in: RoundedRectangle(cornerRadius: MumcordRadius.sm))
                VStack(alignment: .leading, spacing: 0) {
                    // Sanitised by the engine, still shown as plain characters.
                    ParagraphText(card.name, style: .bodyStrong, color: colors.text)
                        .lineLimit(2)
                    LineText(
                        [fileSize(Int64(card.size)), fileTypeLabel(card.name)].filter { !$0.isEmpty }.joined(separator: " · "),
                        style: .caption,
                        color: colors.textMuted
                    )
                }
            }
            HStack(spacing: MumcordSpace.s2) {
                Text(verbatim: "SHA-256 " + (card.state == .done ? card.sha256 : shortChecksum(card.sha256)))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Strings.fileChecksumFull(card.sha256))
                Spacer(minLength: 0)
                MumcordButton(text: Strings.fileCopy, style: .ghost, small: true) {
                    UIPasteboard.general.string = card.sha256
                }
            }
            if case .downloading(let received, _) = card.state {
                ProgressLine(fraction: Double(percentOf(received, card.size)) / 100)
            }
            ParagraphText(
                card.status(nowMs: nowMs),
                style: .small,
                color: problem ? colors.danger : card.state == .done ? colors.success : colors.textSecondary
            )
            .accessibilityIdentifier("file-status")
            if card.state == .done {
                ParagraphText(Strings.fileMatches, style: .caption, color: colors.success)
            }
            FileCardActions(card: card, actions: actions)
        }
        .padding(MumcordSpace.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colors.bgElevated, in: shape)
        .overlay { shape.strokeBorder(colors.border, lineWidth: 1) }
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.spokenText(nowMs: nowMs))
        .accessibilityIdentifier("file-card")
    }
}

private struct ProgressLine: View {
    let fraction: Double
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.colors.bgHover)
                Capsule().fill(theme.colors.accent).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityValue("\(Int(fraction * 100)) %")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

private struct FileCardActions: View {
    let card: FileCard
    let actions: ChatController

    var body: some View {
        HStack(spacing: MumcordSpace.s2) {
            if card.own {
                if card.share?.active == true {
                    MumcordButton(text: Strings.fileStopSharing, style: .secondary, small: true) { actions.stopSharing(card.shareId) }
                        .accessibilityIdentifier("file-stop-sharing")
                }
            } else if card.downloading {
                MumcordButton(text: Strings.actionCancel, style: .secondary, small: true) { actions.cancelDownload(card.shareId) }
                    .accessibilityIdentifier("file-cancel")
            } else if card.state == .done {
                MumcordButton(text: Strings.fileOpen, small: true) { actions.handOver(card, .open) }
                    .accessibilityIdentifier("file-open")
                MumcordButton(text: Strings.fileSave, style: .secondary, small: true) { actions.handOver(card, .save) }
                    .accessibilityIdentifier("file-save")
            } else if offersDownload {
                MumcordButton(text: isFailed ? Strings.fileRetry : Strings.fileDownload, small: true) { actions.askDownload(card.shareId) }
                    .disabled(!card.canDownload)
                    .accessibilityHint(card.downloadBlock.flatMap { $0.text } ?? "")
                    .accessibilityIdentifier("file-download")
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = card.state { return true }
        return false
    }

    private var offersDownload: Bool {
        switch card.state {
        case .available, .failed, .cancelled: true
        default: false
        }
    }
}

/// The chosen files above the message field (the desktop's mockup 1b): name, size, "Checking…"
/// and the reason a file cannot be shared; each can be taken out again. On mobile data the row
/// says so, since a share uploads the file to everyone who downloads it.
struct AttachedFilesView: View {
    let files: [AttachedFile]
    let onMobileData: Bool
    let onRemove: (Int64) -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: MumcordSpace.s1) {
                if onMobileData {
                    ParagraphText(Strings.filesMobileData, style: .caption, color: theme.colors.warning)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: MumcordSpace.s2) {
                        ForEach(files) { file in
                            AttachedChip(file: file, onRemove: onRemove)
                        }
                    }
                }
            }
            .padding(.horizontal, MumcordSpace.s3)
            .padding(.vertical, MumcordSpace.s1)
            .background(theme.colors.bgChat)
        }
    }
}

private struct AttachedChip: View {
    let file: AttachedFile
    let onRemove: (Int64) -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let (line, problem) = chipLine
        let shape = RoundedRectangle(cornerRadius: MumcordRadius.md)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // The name the system gave the file, shown as plain characters.
                LineText(file.name, style: .smallStrong, color: colors.text)
                ParagraphText(line, style: .caption, color: problem ? colors.danger : colors.textMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, MumcordSpace.s1)
            .accessibilityElement(children: .combine)
            MumcordIconButton(icon: MumcordIcons.x, label: Strings.fileChipRemove(file.name)) { onRemove(file.key) }
        }
        .padding(.leading, MumcordSpace.s3)
        // The row of chips scrolls sideways and so proposes no width: a chip with a problem gets
        // a fixed one, so its two lines wrap inside it and the chip grows to hold them.
        .frame(width: problem ? 220 : nil)
        .frame(maxWidth: 220)
        .fixedSize(horizontal: false, vertical: true)
        .background(colors.bgElevated, in: shape)
        .overlay { shape.strokeBorder(problem ? colors.danger : colors.border, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-chip")
    }

    private var chipLine: (String, Bool) {
        let size = file.size.map(fileSize) ?? ""
        switch file.phase {
        case .copying: return (Strings.fileChipChecking, false)
        case .tooLarge: return (Strings.fileChipTooLarge(file.name), true)
        case .unreadable: return (Strings.fileChipUnreadable(file.name), true)
        case .chip(let chip):
            switch chip.state {
            case .ready, .sent: return (size, false)
            case .checking(let done, let total): return (Strings.fileChipCheckingPercent(percentOf(done, total)), false)
            case .failed(let error):
                switch error {
                case .tooLarge: return (Strings.fileChipTooLarge(file.name), true)
                case .unreadable: return (Strings.fileChipUnreadable(file.name), true)
                // The server's own words, untrusted, shown as plain characters.
                case .serverRefused(let detail): return (Strings.fileChipRefused(detail), true)
                case .other: return (Strings.fileChipFailed(file.name), true)
                }
            }
        }
    }
}

/// The confirmation before a download (FR-5.112, FR-7.22): name, size, sender and the full
/// checksum; nothing of the file is loaded before "Download". For a program or script the
/// warning takes its place, with "Don't download" first.
struct DownloadFileSheet: View {
    let card: FileCard
    let onMobileData: Bool
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        SheetOverlay(title: card.risky ? Strings.fileRiskyTitle : Strings.fileConfirmTitle, onDismiss: actions.cancelDownloadAsk) {
            if card.risky {
                MumcordBanner(text: Strings.fileRisky(card.name, card.senderName), icon: MumcordIcons.alert, tone: .warning, horizontalMargin: 0)
            }
            DetailLine(label: Strings.fileConfirmName, value: card.name)
            DetailLine(
                label: Strings.fileConfirmSize,
                value: fileSize(Int64(card.size)) + (onMobileData ? " · " + Strings.filesMobileData : ""),
                emphasis: onMobileData
            )
            DetailLine(label: Strings.fileConfirmFrom, value: card.senderName)
            DetailLine(label: Strings.fileConfirmChecksum, value: card.sha256, monospace: true)
            ParagraphText(Strings.fileConfirmStorage, style: .caption, color: theme.colors.textMuted)
            if card.risky {
                MumcordButton(text: Strings.fileDontDownload, fullWidth: true, action: actions.cancelDownloadAsk)
                MumcordButton(text: Strings.fileDownloadAnyway, style: .secondary, fullWidth: true, action: actions.confirmDownload)
                    .accessibilityIdentifier("file-confirm-download")
            } else {
                MumcordButton(text: Strings.fileDownload, fullWidth: true, action: actions.confirmDownload)
                    .accessibilityIdentifier("file-confirm-download")
                MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.cancelDownloadAsk)
            }
        }
        .accessibilityIdentifier("file-confirm")
    }
}

/// The warning once more before a downloaded program or script is opened (FR-7.29).
struct OpenRiskyFileSheet: View {
    let card: FileCard
    let actions: ChatController

    var body: some View {
        SheetOverlay(title: Strings.fileRiskyTitle, onDismiss: actions.dismissSheet) {
            Paragraph(Strings.fileRisky(card.name, card.senderName))
            MumcordButton(text: Strings.fileDontOpen, fullWidth: true, action: actions.dismissSheet)
            MumcordButton(text: Strings.fileOpenAnyway, style: .secondary, fullWidth: true, action: actions.confirmOpen)
                .accessibilityIdentifier("file-open-anyway")
        }
    }
}

private struct DetailLine: View {
    let label: String
    let value: String
    var monospace = false
    var emphasis = false
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        VStack(alignment: .leading, spacing: 0) {
            LineText(label, style: .caption, color: colors.textMuted)
            // Untrusted text from the offer, shown as plain characters.
            if monospace {
                Text(verbatim: value)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ParagraphText(value, style: .body, color: emphasis ? colors.warning : colors.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The system's share sheet with a downloaded file, for "Save": "Save to Files", "Save Video"
/// or "Save Image" to the photo library, or another app. `onDone` says whether it was used.
struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onDone: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            if let error { AppLog.write("saving a downloaded file failed: \(type(of: error))") }
            onDone(completed)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
