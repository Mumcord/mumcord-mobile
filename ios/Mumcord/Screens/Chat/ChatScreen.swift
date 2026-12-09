// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

/// How times and days are written: the phone's calendar and time zone, today's date and its
/// 12 or 24 hour setting.
struct ChatClock {
    let calendar: Calendar
    let today: ChatDay
    private let timeFormat: DateFormatter
    private let dateFormat: DateFormatter

    init(calendar: Calendar = .current, now: Date = Date(), locale: Locale = .current) {
        self.calendar = calendar
        today = ChatDay(now, calendar: calendar)
        timeFormat = DateFormatter()
        timeFormat.locale = locale
        timeFormat.timeZone = calendar.timeZone
        timeFormat.dateStyle = .none
        timeFormat.timeStyle = .short
        dateFormat = DateFormatter()
        dateFormat.locale = locale
        dateFormat.timeZone = calendar.timeZone
        dateFormat.dateStyle = .long
        dateFormat.timeStyle = .none
    }

    func time(_ epochMs: Int64) -> String {
        timeFormat.string(from: Date(timeIntervalSince1970: Double(epochMs) / 1000))
    }

    func date(_ day: ChatDay) -> String {
        day.date(calendar: calendar).map(dateFormat.string(from:)) ?? ""
    }
}

private let rowGap: CGFloat = 12
private let mentionListMaxHeight: CGFloat = 216
private let mentionRowsWithoutScrolling = 3
private let loadOlderWithinRows = 6
private let noticeSeconds: UInt64 = 4
private let announcementSeconds: UInt64 = 2
/// How close to its newest end the list counts as showing the newest message.
private let atBottomSlack: CGFloat = 12

/// The chat of one channel or person: header, the messages with the newest at the bottom, and
/// the input bar with the reply bar and the `@` suggestions above it.
struct ChatScreen: View {
    let state: ChatUiState
    let actions: ChatController
    let loader: ChatImageLoader
    let clock: ChatClock
    /// Set for a private conversation: the way back to the conversation list.
    var onBack: (() -> Void)?
    @Environment(\.mumcordTheme) private var theme

    private var subtitle: String {
        guard let peer = state.peer else { return Strings.chatSubtitle(state.people, state.serverName) }
        return peer.online ? Strings.conversationOnline(state.serverName) : Strings.conversationOffline(state.serverName)
    }

    var body: some View {
        KeyboardLifted { column }
        // On a new message only: an edit by somebody else is not announced, and a message
        // that was deleted is not announced at all.
        .onChange(of: newestFromOthers?.id) { _, id in
            if id != nil, let newestFromOthers, !newestFromOthers.deleted { announce(newestFromOthers) }
        }
        // What the user just did to an own message, said politely; put away again after a
        // moment, so the same words are said the next time too.
        .task(id: state.announcement) {
            guard let announcement = state.announcement else { return }
            var words = AttributedString(announcement.text)
            words.accessibilitySpeechAnnouncementPriority = .low
            AccessibilityNotification.Announcement(words).post()
            try? await Task.sleep(nanoseconds: announcementSeconds * 1_000_000_000)
            if !Task.isCancelled { actions.announced() }
        }
        // On a change, not when the banner appears: a switch between one column and two builds
        // the chat again, and the notice on screen must not be read out a second time.
        .onChange(of: state.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice.text).post() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-screen")
    }

    private var column: some View {
        VStack(spacing: 0) {
            MumcordAppBar(
                // A person's name stands as it is; only a channel gets the "#".
                title: state.peer == nil ? Strings.chatTitle(state.title) : state.title,
                border: true,
                onBack: onBack,
                backLabel: Strings.conversationBack,
                leading: { EmptyView() },
                subtitle: {
                    MumcordDot(off: state.peer?.online == false)
                    MumcordAppBarSubtitle(text: subtitle)
                },
                actions: { EmptyView() }
            )
            ZStack {
                content
                if state.newMessages > 0 {
                    MumcordPill(
                        text: Strings.chatNewMessages(state.newMessages),
                        icon: MumcordIcons.chevronDown,
                        action: actions.scrollToNewest
                    )
                    .accessibilityIdentifier("chat-new-messages")
                    .padding(.bottom, MumcordSpace.s1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                if let notice = state.notice {
                    NoticeBanner(notice: notice, onDismiss: actions.dismissNotice)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.colors.bgChat)
            ChatComposer(state: state, actions: actions)
        }
    }

    @ViewBuilder private var content: some View {
        if state.loading {
            CenteredNote(text: Strings.chatLoading)
        } else if state.loadFailed {
            VStack(spacing: MumcordSpace.s3) {
                Paragraph(Strings.chatLoadFailed)
                MumcordButton(text: Strings.chatRetry, style: .secondary, action: actions.reload)
            }
            .padding(MumcordSpace.s6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.empty {
            CenteredNote(text: Strings.chatEmpty)
                .accessibilityIdentifier("chat-empty")
        } else {
            MessageList(state: state, actions: actions, loader: loader, clock: clock)
        }
    }

    private var newestFromOthers: ChatMessage? {
        for row in state.rows.reversed() {
            if case .message(let row) = row, !row.message.own { return row.message }
        }
        return nil
    }

    /// Says the newest message of somebody else to a screen reader, politely: it waits until
    /// the reader has finished what it is saying.
    private func announce(_ message: ChatMessage) {
        let text = message.content.plainText()
        var words = AttributedString(Strings.chatAnnounce(message.senderName, text.isEmpty ? Strings.chatImageWord : text))
        words.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(words).post()
    }
}

private struct CenteredNote: View {
    let text: String

    var body: some View {
        Paragraph(text)
            .multilineTextAlignment(.center)
            .padding(MumcordSpace.s6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What the app says about something it just did, for a few seconds; a tap puts it away.
private struct NoticeBanner: View {
    let notice: ChatNotice
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            MumcordBanner(
                text: notice.text,
                icon: notice == .gifSaved ? MumcordIcons.star : notice == .fileSaved ? MumcordIcons.check : MumcordIcons.alert,
                tone: notice == .gifSaved || notice == .fileSaved ? .info : .warning
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Strings.chatNoticeDismiss)
        .accessibilityIdentifier("chat-notice")
        .padding(.top, MumcordSpace.s2)
        .task(id: notice) {
            try? await Task.sleep(nanoseconds: noticeSeconds * 1_000_000_000)
            if !Task.isCancelled { onDismiss() }
        }
    }
}

extension ChatNotice {
    /// What the notice banner says.
    var text: String {
        switch self {
        case .gifSaved: Strings.gifSaved
        case .gifNotSaved: Strings.gifNotSaved
        case .imageUnreadable: Strings.chatImageUnreadable
        case .changeFailed: Strings.chatChangeFailed
        case .deleteFailed: Strings.chatDeleteFailed
        case .tooManyFiles: Strings.filesTooMany
        case .filesNotSent: Strings.filesNotSent
        case .downloadNotStarted: Strings.fileDownloadNotStarted
        case .fileGone: Strings.fileGone
        case .fileSaved: Strings.fileSaved
        case .fileNotSaved: Strings.fileNotSaved
        case .reactionFailed: Strings.reactionsFailed
        case .reactionMessageFull: Strings.reactionsMessageFull
        case .reactionPersonFull: Strings.reactionsPersonFull
        }
    }
}

extension ChatAnnouncement {
    /// What a screen reader is told.
    var text: String {
        switch self {
        case .edited: Strings.chatEditAnnounce
        case .deleted: Strings.chatMessageDeleted
        case .editNotSent: Strings.chatEditNotSentLabel
        case .notDeletedYet: Strings.chatNotDeletedYetLabel
        case .reactionAdded: Strings.reactionsAdded
        case .reactionRemoved: Strings.reactionsRemoved
        }
    }
}

// MARK: The list

/// Where the newest end of the list is. Far away while that end is not laid out at all.
private struct NewestEdgeKey: PreferenceKey {
    static let defaultValue = -CGFloat.infinity

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private let newestAnchor = "chat-newest"
private let listSpace = "chat-list-space"

private extension View {
    /// Turns a view upside down. The list is laid out from the bottom by turning it over and
    /// every row back: its start is then the newest message, and older pages are added at the
    /// far end, so reading them in never moves what is on screen.
    func upsideDown() -> some View {
        scaleEffect(x: 1, y: -1, anchor: .center)
    }
}

private struct MessageList: View {
    let state: ChatUiState
    let actions: ChatController
    let loader: ChatImageLoader
    let clock: ChatClock

    var body: some View {
        // Row 0 is the newest.
        let rows = Array(state.rows.reversed())
        GeometryReader { viewport in
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: rowGap) {
                        Color.clear
                            .frame(height: 1)
                            .id(newestAnchor)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: NewestEdgeKey.self,
                                        value: proxy.frame(in: .named(listSpace)).minY
                                    )
                                }
                            }
                            .accessibilityHidden(true)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            rowView(row)
                                .upsideDown()
                                // Screen readers go through the rows from the oldest to the newest.
                                .accessibilitySortPriority(Double(index))
                                .onAppear {
                                    if index >= rows.count - loadOlderWithinRows { actions.loadOlder() }
                                }
                        }
                        if state.loadingOlder {
                            HistoryNote(text: Strings.chatLoadingOlder).upsideDown()
                        } else if state.historyStart {
                            HistoryNote(text: Strings.chatHistoryStart).upsideDown()
                        }
                    }
                    .padding(EdgeInsets(top: MumcordSpace.s3, leading: MumcordSpace.s2, bottom: MumcordSpace.s2, trailing: MumcordSpace.s2))
                    // A chat with few messages starts under the header, as in the mockup: in
                    // the list turned over, that is the far end.
                    .frame(minHeight: viewport.size.height, alignment: .bottom)
                }
                .coordinateSpace(name: listSpace)
                .scrollDismissesKeyboard(.immediately)
                .onPreferenceChange(NewestEdgeKey.self) { edge in
                    actions.setAtBottom(edge >= -atBottomSlack)
                }
                .onChange(of: state.scrollToken) {
                    scroller.scrollTo(newestAnchor, anchor: .top)
                }
            }
        }
        .upsideDown()
        .accessibilityIdentifier("chat-list")
    }

    @ViewBuilder
    private func rowView(_ row: ChatRow) -> some View {
        switch row {
        case .day(let day):
            MumcordDaySeparator(text: dayText(day))
        case .message(let row):
            MessageItem(row: row, actions: actions, loader: loader, clock: clock)
        case .pending(let send, let showHeader):
            PendingItem(send: send, showHeader: showHeader, selfName: state.selfName, actions: actions)
        case .hint(let hint):
            MumcordChatHint(text: hint.text)
                .accessibilityIdentifier("chat-hint")
        }
    }

    private func dayText(_ day: ChatDay) -> String {
        switch dayLabel(day, today: clock.today, calendar: clock.calendar) {
        case .today: Strings.chatDayToday
        case .yesterday: Strings.chatDayYesterday
        case .date(let day): clock.date(day)
        }
    }
}

private struct HistoryNote: View {
    let text: String
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        ParagraphText(text, style: .caption, color: theme.colors.textMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, MumcordSpace.s2)
    }
}

// MARK: Writing

/// Its content lifted above the keyboard. The bars under it (voice bar, tab bar) already take
/// part of the keyboard's height, so only what is left of it is padded.
struct KeyboardLifted<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Where the keyboard begins on the screen, or the bottom of the screen without one.
    @Environment(\.keyboardTop) private var keyboardTop
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            let lift = max(0, area.frame(in: .global).maxY - keyboardTop)
            content()
                .padding(.bottom, lift)
                // With Reduce Motion the input bar jumps to its place instead of gliding there.
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: lift)
        }
    }
}

/// The reply bar or the edit bar, the `@` suggestions, the counter and the input bar; also under
/// a stream in the right column of two columns. While a message is being edited the field holds
/// its text and the bar above it saves or gives up; pictures cannot be added by editing.
struct ChatComposer: View {
    let state: ChatUiState
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        VStack(spacing: 0) {
            if let edit = state.edit {
                MumcordEditBar(
                    title: Strings.chatEditing,
                    text: edit.original.components(separatedBy: .newlines).first ?? "",
                    cancelText: Strings.actionCancel,
                    cancelLabel: Strings.chatEditCancel,
                    saveText: Strings.chatEditSaveShort,
                    saveLabel: Strings.chatEditSave,
                    saveEnabled: state.canSend,
                    onCancel: actions.cancelEdit,
                    onSave: actions.send
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("chat-edit-bar")
            } else if let reply = state.reply {
                MumcordReplyBar(
                    // Both are untrusted text and shown as plain characters.
                    title: Strings.chatReplyingTo(reply.quote.name),
                    text: reply.quote.snippet.isEmpty ? Strings.chatImageWord : reply.quote.snippet,
                    closeLabel: Strings.chatReplyCancel,
                    onClose: actions.cancelReply
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("chat-reply-bar")
            }
            if !state.mentions.isEmpty {
                MentionList(mentions: state.mentions, onPick: actions.pickMention)
            }
            if state.edit == nil {
                AttachedFilesView(files: state.attached, onMobileData: state.onMobileData, onRemove: actions.removeAttached)
            }
            if let left = state.charactersLeft {
                ParagraphText(
                    left >= 0 ? Strings.chatCharactersLeft(left) : Strings.chatCharactersOver(-left),
                    style: .caption,
                    color: left >= 0 ? colors.textMuted : colors.danger
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, MumcordSpace.s4)
                .padding(.vertical, MumcordSpace.s1)
                .background(colors.bgChat)
            }
            MumcordInputBar(
                text: Binding(
                    get: { state.draft },
                    set: { text in
                        // The field does not say where its cursor is; an edit happens at it.
                        if text != state.draft {
                            actions.changeDraft(text, cursor: cursorAfterEdit(old: state.draft, new: text))
                        }
                    }
                ),
                placeholder: Strings.chatPlaceholder(state.title),
                fieldIdentifier: "chat-input",
                leading: {
                    if state.edit == nil {
                        // In a channel the button also attaches files (FR-5.114), so it shows a paperclip.
                        MumcordIconButton(
                            icon: state.chat.isChannel ? MumcordIcons.paperclip : MumcordIcons.image,
                            label: state.chat.isChannel ? Strings.attachTitle : Strings.chatAddImage,
                            action: actions.openImageSources
                        )
                            .accessibilityIdentifier("chat-add-image")
                        MumcordIconButton(icon: MumcordIcons.gif, label: Strings.chatAddGif, action: actions.openGifs)
                            .accessibilityIdentifier("chat-add-gif")
                    }
                },
                trailing: {
                    if state.edit == nil {
                        // Drawn as in the mockup also while there is nothing to send; a tap then
                        // does nothing.
                        MumcordIconButton(
                            icon: MumcordIcons.send,
                            label: Strings.chatSend,
                            style: .accent,
                            action: actions.send
                        )
                        .accessibilityIdentifier("chat-send")
                    }
                }
            )
        }
    }
}

private struct MentionList: View {
    let mentions: [MentionCandidate]
    let onPick: (MentionCandidate) -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        // A few names are shown as they are; more of them scroll in a box of fixed height.
        Group {
            if mentions.count > mentionRowsWithoutScrolling {
                ScrollView { list }.frame(height: mentionListMaxHeight)
            } else {
                list
            }
        }
        .padding(.vertical, MumcordSpace.s2)
        .frame(maxWidth: .infinity)
        .background(theme.colors.bgChat)
    }

    private var list: some View {
        MumcordList {
            ForEach(Array(mentions.enumerated()), id: \.offset) { index, candidate in
                MumcordListRow(
                    // The name is untrusted text and shown as plain characters.
                    title: Strings.chatMentionItem(candidate.name),
                    icon: candidate.session == nil ? MumcordIcons.users : MumcordIcons.user,
                    divider: index > 0,
                    action: { onPick(candidate) }
                )
                .accessibilityIdentifier("chat-mention")
            }
        }
    }
}
