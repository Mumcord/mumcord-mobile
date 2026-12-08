// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI
import UIKit

private let mentionTint = 0.28
private let quoteEdge: CGFloat = 3
private let holdSeconds = 0.45

private extension View {
    /// Holding the view starts `action`, with the short tap of the phone that confirms a hold.
    /// It runs next to the other gestures, so it never keeps the list from scrolling or a link
    /// from being tapped.
    func onHold(_ action: @escaping () -> Void) -> some View {
        simultaneousGesture(
            LongPressGesture(minimumDuration: holdSeconds).onEnded { _ in
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                action()
            }
        )
    }
}

/// One message of somebody (or an own one that is out). Holding its text opens its actions
/// (reply, for an own one edit and delete, for one of somebody else report); the small "more"
/// button at its end does the same. A screen reader gets the message as one stop: who, when and
/// what, with the same actions, opening its pictures and its links. A deleted message keeps its
/// place with name and time and offers nothing.
struct MessageItem: View {
    let row: MessageRow
    let actions: ChatController
    let loader: ChatImageLoader
    let clock: ChatClock
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            messageView
            if let reactions = row.reactions {
                // Under the text, in line with it; outside the message's one stop, so every chip
                // can be reached and read on its own.
                ReactionChips(messageId: row.message.id, row: reactions, actions: actions)
                    .padding(.leading, MumcordSpace.s2 + MumcordAvatarSize.large.diameter + MumcordSpace.s3)
                    .padding(.trailing, MumcordSpace.s2)
            }
        }
    }

    @ViewBuilder private var messageView: some View {
        let message = row.message
        let mentioned = message.mentionsMe && !message.own
        let time = clock.time(message.sentAtMs)
        let edited = message.editedAtMs != nil && !message.deleted ? Strings.chatEdited : nil
        let open = { actions.openActions(message) }
        MumcordMessage(
            // The name is untrusted text and shown as plain characters.
            author: message.senderName,
            time: time,
            initials: message.senderName.initials(1),
            colorSlot: avatarSlot(message.senderName),
            showHeader: row.showHeader,
            highlighted: mentioned || row.editing,
            edited: edited,
            reservesMore: message.hasActions
        ) {
            if message.deleted {
                MumcordDeletedMessage(text: Strings.chatMessageDeleted)
                    .accessibilityIdentifier("chat-deleted")
            } else if let card = message.file {
                // A shared file shows as its card; the message's text is the line for other clients.
                FileCardView(card: card, actions: actions)
                if let edited, !row.showHeader {
                    ParagraphText(edited, style: .caption, color: theme.colors.textMuted)
                }
            } else {
                // In a message without the line of name and time, the marker ends the text.
                MessageBody(row: row, edited: row.showHeader ? nil : edited, actions: actions, loader: loader, onHold: open)
            }
            if let pending = message.pendingChange {
                PendingChangeLines(messageId: message.id, pending: pending, actions: actions)
            }
        }
        // A file card keeps its buttons reachable; any other message is one stop.
        .accessibilityElement(children: message.file == nil || message.deleted ? .ignore : .contain)
        .accessibilityLabel(message.spokenText(time: time, edited: edited))
        .accessibilityValue(mentioned ? Strings.chatMentionsYou : "")
        .accessibilityActions {
            // The titles are given as plain characters: a host name is untrusted text.
            if row.canReact {
                Button(action: { actions.openPicker(message.id) }, label: { Text(verbatim: Strings.reactionsReact) })
            }
            if !message.reactions.isEmpty, !message.deleted {
                Button(action: { actions.openReactions(message.id) }, label: { Text(verbatim: Strings.reactionsView) })
            }
            if message.hasActions {
                Button(action: { actions.startReply(message) }, label: { Text(verbatim: Strings.chatReplyAction) })
            }
            if message.own, !message.deleted, case .text = message.edit {
                Button(action: { actions.startEdit(message.id) }, label: { Text(verbatim: Strings.chatEditAction) })
            }
            if message.canDelete {
                Button(action: { actions.askDelete(message.id) }, label: { Text(verbatim: Strings.chatDeleteAction) })
            }
            if actions.canReport(message) {
                Button(action: { actions.report(message) }, label: { Text(verbatim: Strings.reportAction) })
            }
            if let pending = message.pendingChange {
                if pending.state == .expired {
                    Button(action: { actions.discardChange(message.id) }, label: { Text(verbatim: Strings.chatChangeDismiss) })
                } else {
                    Button(action: { actions.retryChange(message.id) }, label: { Text(verbatim: Strings.chatRetry) })
                    if pending.kind == .edit {
                        Button(action: { actions.discardChange(message.id) }, label: { Text(verbatim: Strings.chatEditDiscard) })
                    }
                }
            }
            ForEach(message.imageSources(), id: \.self) { source in
                Button(action: { actions.openViewer(source) }, label: { Text(verbatim: Strings.chatImageOpenAction) })
                if case .remote(let url, true) = source {
                    Button(action: { actions.addGif(url) }, label: { Text(verbatim: Strings.chatGifAddAction) })
                }
            }
            // A link whose text names another address still asks first.
            ForEach(message.content.links(), id: \.url) { link in
                Button(action: { actions.tapLink(link) }, label: { Text(verbatim: Strings.linkWarningOpen + ": " + link.host) })
            }
        }
        .accessibilityIdentifier("chat-message")
        // Outside the message's one stop, so it can be reached and tapped on its own.
        .overlay(alignment: .topTrailing) {
            if message.hasActions {
                MumcordMessageMoreButton(label: Strings.chatMessageActions, action: open)
            }
        }
    }
}

extension ChatMessage {
    /// The pictures of the message in their order: those sent inside it and those its links
    /// point to.
    func imageSources() -> [ChatImageSource] {
        content.blocks.flatMap { block -> [ChatImageSource] in
            switch block {
            case .paragraph(let spans):
                spans.inlineMedia().map { ChatImageSource.remote(url: $0.url, gif: $0.kind == .gif) }
            case .image(let image):
                [imageSource(image)]
            case .quote, .code:
                []
            }
        }
    }

    func imageSource(_ image: ImageRef) -> ChatImageSource {
        switch image {
        case .embedded(let imageId, _, let width, let height, _, _):
            .embedded(chat: chat, messageId: id, imageId: imageId, width: Int(width), height: Int(height))
        case .remote(let link):
            .remote(url: link.url, gif: link.kind == .gif)
        }
    }

    /// The message as a screen reader says it: who, when, what it answers, its text and a word
    /// for each picture, and whether it was edited. A deleted message is only its name, time
    /// and "Message deleted". All of it is untrusted text and only ever spoken.
    func spokenText(time: String, edited: String? = nil) -> String {
        var parts = [senderName, time]
        if deleted {
            parts.append(Strings.chatMessageDeleted)
            return parts.joined(separator: ", ")
        }
        if let reply = content.reply {
            parts.append(Strings.chatReplyingTo(reply.name))
        }
        if let file {
            parts.append(file.spokenText(nowMs: Int64(Date().timeIntervalSince1970 * 1000)))
            if let edited { parts.append(edited) }
            return parts.joined(separator: ", ")
        }
        let text = content.spokenText()
        if !text.isEmpty { parts.append(text) }
        for source in imageSources() {
            if case .remote(_, true) = source {
                parts.append(Strings.chatGifWord)
            } else {
                parts.append(Strings.chatImageWord)
            }
        }
        if content.truncated { parts.append(Strings.chatTruncated) }
        if let edited { parts.append(edited) }
        return parts.joined(separator: ", ")
    }
}

/// The text and pictures of a message. `edited` is the marker that ends a message shown
/// without its line of name and time.
private struct MessageBody: View {
    let row: MessageRow
    let edited: String?
    let actions: ChatController
    let loader: ChatImageLoader
    let onHold: () -> Void
    @Environment(\.mumcordTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let message = row.message
        let colors = theme.colors
        let reply = onHold
        // An edit that other people have not received yet is greyed like a message on its way.
        let textColor = message.pendingChange == nil || message.pendingChange?.state == .expired ? colors.text : colors.textSecondary
        let blocks = message.content.blocks
        let markerInText: Bool = {
            guard edited != nil, case .paragraph(let spans)? = blocks.last else { return false }
            return spans.contains { !$0.text.isEmpty }
        }()
        if let quote = message.content.reply {
            // Both are untrusted text and shown as plain characters. Once the original was
            // edited or deleted, the words quoted from it are not shown any more.
            let words: String = switch row.original {
            case .deleted: Strings.chatMessageDeleted
            case .edited(let snippet): snippet
            case nil: quote.snippet
            }
            MumcordReplyQuote(name: quote.name, text: words.isEmpty ? Strings.chatImageWord : words, italic: row.original == .deleted)
                .onHold(reply)
        }
        ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
            switch block {
            case .paragraph(let spans):
                if spans.contains(where: { !$0.text.isEmpty }) {
                    ChatParagraph(
                        spans: spans,
                        onLink: actions.tapLink,
                        color: textColor,
                        marker: markerInText && index == blocks.count - 1 ? edited : nil
                    )
                    .onHold(reply)
                }
                ForEach(spans.inlineMedia(), id: \.url) { link in
                    InlineImage(source: .remote(url: link.url, gif: link.kind == .gif), actions: actions, loader: loader)
                }
            case .quote(let spans):
                ChatParagraph(spans: spans, onLink: actions.tapLink, color: colors.textSecondary)
                    .padding(.leading, MumcordSpace.s3 + quoteEdge)
                    .overlay(alignment: .leading) { colors.borderStrong.frame(width: quoteEdge) }
                    .padding(.vertical, 2)
                    .onHold(reply)
            case .code(let text):
                ScrollView(.horizontal, showsIndicators: false) {
                    // Shown exactly as it was sent.
                    Text(verbatim: text)
                        .font(.system(size: TextToken.small.size * scale, design: .monospaced))
                        .foregroundStyle(textColor)
                        .padding(.horizontal, MumcordSpace.s3)
                        .padding(.vertical, MumcordSpace.s2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.bgElevated, in: RoundedRectangle(cornerRadius: MumcordRadius.md))
                .padding(.vertical, 2)
                .onHold(reply)
            case .image(let image):
                InlineImage(source: message.imageSource(image), actions: actions, loader: loader)
            }
        }
        ForEach(message.previewLinks(), id: \.url) { link in
            LinkPreviewCard(link: link, message: message, actions: actions, loader: loader)
        }
        if let edited, !markerInText {
            ParagraphText(edited, style: .caption, color: colors.textMuted)
        }
        if message.content.truncated {
            ParagraphText(Strings.chatTruncated, style: .caption, color: colors.textMuted)
                .padding(.top, 2)
        }
    }
}

/// Under an own message whose edit or deletion other people have not received yet: what is the
/// matter, and what can be done about it.
private struct PendingChangeLines: View {
    let messageId: String
    let pending: PendingChange
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        ParagraphText(words, style: .caption, color: theme.colors.danger)
            .padding(.top, 2)
            .accessibilityIdentifier("chat-change-pending")
        HStack(spacing: MumcordSpace.s2) {
            if pending.state == .expired {
                MumcordButton(text: Strings.chatChangeDismiss, style: .ghost, small: true) { actions.discardChange(messageId) }
            } else {
                MumcordButton(text: Strings.chatRetry, style: .secondary, small: true) { actions.retryChange(messageId) }
                    .accessibilityIdentifier("chat-change-retry")
                // A deletion that waits has erased the text already; there is nothing to go back to.
                if pending.kind == .edit {
                    MumcordButton(text: Strings.chatEditDiscard, style: .ghost, small: true) { actions.discardChange(messageId) }
                        .accessibilityIdentifier("chat-change-discard")
                }
            }
        }
        .padding(.top, MumcordSpace.s1)
    }

    private var words: String {
        let reason = pending.state == .refused ? Strings.chatChangeRefused : Strings.chatChangeNotConnected
        if pending.state == .expired { return Strings.chatEditExpired }
        if pending.kind == .delete { return Strings.chatNotDeletedYet + " " + reason }
        return [Strings.chatEditNotSent, reason, Strings.chatChangeOthersOriginal].joined(separator: " ")
    }
}

/// A picture of a message. A tap opens it large; holding a GIF keeps it as a favourite.
private struct InlineImage: View {
    let source: ChatImageSource
    let actions: ChatController
    let loader: ChatImageLoader

    var body: some View {
        ChatInlineImage(source: source, loader: loader, onOpen: { actions.openViewer(source) }, onLongPress: addFavourite)
            .padding(.top, 6)
    }

    /// Set for a GIF that can be kept as a favourite.
    private var addFavourite: (() -> Void)? {
        guard case .remote(let url, true) = source else { return nil }
        return {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            actions.addGif(url)
        }
    }
}

/// A paragraph of runs as styled plain text. A tap on a link is reported to `onLink` and opens
/// nothing by itself.
private struct ChatParagraph: View {
    let spans: [Span]
    let onLink: (SafeLink) -> Void
    var color: Color?
    /// "(edited)" in the style of the time, at the end of the text.
    var marker: String?
    @Environment(\.mumcordTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let colors = theme.colors
        let content = chatText(spans, styles: styles)
        ParagraphText(content.text + markerText, style: .body, color: color ?? colors.text)
            .tint(colors.accentText)
            // The only way a tap on a run leads anywhere: the placeholder of the run is looked
            // up among the links of this paragraph. Everything else ends here, handled.
            .environment(\.openURL, OpenURLAction { url in
                if let link = chatLink(for: url, in: content.links) { onLink(link) }
                return .handled
            })
    }

    private var markerText: AttributedString {
        guard let marker else { return AttributedString() }
        var text = AttributedString(" " + marker)
        text.font = Font(MumcordFonts.font(.caption, scale: scale))
        text.foregroundColor = theme.colors.textMuted
        return text
    }

    private var styles: ChatTextStyles {
        let colors = theme.colors
        let scale = scale
        return ChatTextStyles(
            font: { bold, italic, code in chatFont(bold: bold, italic: italic, code: code, scale: scale) },
            link: colors.accentText,
            mention: colors.accentText,
            mentionBackground: colors.accent.opacity(mentionTint),
            codeBackground: colors.bgElevated,
            host: colors.textMuted
        )
    }
}

/// The font of a run of message text at the Dynamic Type factor `scale`.
private func chatFont(bold: Bool, italic: Bool, code: Bool, scale: CGFloat) -> Font {
    if code {
        var font = Font.system(size: TextToken.small.size * scale, design: .monospaced)
        if bold { font = font.bold() }
        if italic { font = font.italic() }
        return font
    }
    let font = MumcordFonts.font(bold ? TextToken.body.with(weight: 700) : .body, scale: scale)
    return Font(italic ? MumcordFonts.slanted(font) : font)
}

/// An own message on its way, or one that did not get out, with what can be done about it.
struct PendingItem: View {
    let send: PendingSend
    let showHeader: Bool
    let selfName: String
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        MumcordMessage(
            author: selfName,
            time: "",
            initials: selfName.initials(1),
            colorSlot: avatarSlot(selfName),
            showHeader: showHeader
        ) {
            if case .text(_, let reply?) = send.content {
                MumcordReplyQuote(name: reply.name, text: reply.snippet.isEmpty ? Strings.chatImageWord : reply.snippet)
            }
            ParagraphText(text, style: .body, color: colors.textSecondary)
            if let failure = send.failure {
                ParagraphText(failureText(failure), style: .caption, color: colors.danger)
                HStack(spacing: MumcordSpace.s2) {
                    if failure == .notSent {
                        MumcordButton(text: Strings.chatRetry, style: .secondary, small: true) { actions.retry(send.id) }
                            .accessibilityIdentifier("chat-retry")
                    }
                    MumcordButton(text: Strings.chatDiscard, style: .ghost, small: true) { actions.discard(send.id) }
                }
                .padding(.top, MumcordSpace.s1)
            } else {
                ParagraphText(Strings.chatSending, style: .caption, color: colors.textMuted)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-pending")
    }

    /// What is being sent; the typed text is shown as plain characters.
    private var text: String {
        switch send.content {
        case .text(let text, _): text
        case .image: Strings.chatImageWord
        case .gif: Strings.chatGifWord
        }
    }

    private func failureText(_ failure: SendFailure) -> String {
        if failure == .notSent { return Strings.chatNotSent }
        if case .image = send.content { return Strings.chatImageRefused }
        return Strings.chatRefused
    }
}
