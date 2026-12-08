// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

/// Consecutive messages of one sender within this time share one avatar and name, as on desktop.
let groupGapMs: Int64 = 5 * 60 * 1000

/// The counter appears once this share of the text limit is used.
private let counterFrom = 0.9

/// The message a reply is being written to.
struct ReplyTarget: Equatable {
    let messageId: String
    let quote: ReplyQuote
}

/// What a message that is on its way, or did not get out, consists of.
enum PendingContent: Equatable {
    case text(String, reply: ReplyQuote?)
    /// A picture from the photo library or the camera, in its original encoding.
    case image(bytes: Data, mime: String)
    case gif(url: String)
}

enum SendFailure: Equatable {
    /// It did not get out; trying again may work.
    case notSent
    /// The server or the size rules refuse it; trying again cannot work.
    case refused
}

/// An own message that is being sent (`failure` nil) or could not be sent.
struct PendingSend: Equatable, Identifiable {
    let id: Int64
    let content: PendingContent
    var failure: SendFailure?
}

/// An image of a message, as the image loader is asked for it.
enum ChatImageSource: Hashable {
    /// Sent inside the message; `width` and `height` are known before it is loaded.
    case embedded(chat: ChatId, messageId: String, imageId: String, width: Int, height: Int)
    /// On the web. `gif` marks one that can be kept as a GIF favourite.
    case remote(url: String, gif: Bool)
}

enum ChatSheetKind: Equatable {
    case gifs
    case imageSource
}

enum ChatNotice: Equatable {
    case gifSaved
    case gifNotSaved
    case imageUnreadable
    case changeFailed
    case deleteFailed
    case tooManyFiles
    case filesNotSent
    case downloadNotStarted
    case fileGone
    case fileSaved
    case fileNotSaved
    case reactionFailed
    /// The message has the most different emoji it can carry.
    case reactionMessageFull
    /// The user has the most different reactions on the message.
    case reactionPersonFull
}

/// The own message whose text is in the message field for editing.
struct EditTarget: Equatable {
    let messageId: String
    /// The text that was loaded into the field; saving it unchanged changes nothing.
    let original: String
    /// What was typed before editing began; it comes back when editing ends.
    let putAside: String
    let putAsideCursor: Int
    /// The edit is on its way to the engine.
    var saving = false
}

/// What "Edit" is on a message when its actions are opened.
enum EditAction: Equatable {
    /// Not offered: not an own message, nothing to edit, or sent too long ago.
    case hidden
    /// Shown without function: the message field cannot express what the message holds.
    case unsupported
    case offered
}

/// The actions of one message, as they were when the user asked for them.
struct MessageActions: Equatable {
    let messageId: String
    let edit: EditAction
}

/// What the user just did to an own message, said to a screen reader.
enum ChatAnnouncement: Equatable {
    case edited
    case deleted
    case editNotSent
    case notDeletedYet
    case reactionAdded
    case reactionRemoved
}

/// Everything the chat screen remembers about the chat that is open. It is replaced when
/// another chat opens, except for what the user typed.
struct ChatLocal: Equatable {
    var chat: ChatId?
    /// Oldest first, every id once.
    var messages: [ChatMessage] = []
    var hasMore = false
    /// An older page was read, so the list says where the history begins.
    var pagedOlder = false
    /// The first page is being read.
    var loading = false
    var loadingOlder = false
    var loadFailed = false
    var draft = ""
    /// Where the cursor is in `draft`, in UTF-16 units; the `@` autocomplete looks at the word
    /// before it.
    var cursor = 0
    var reply: ReplyTarget?
    var mentions: [MentionCandidate] = []
    var pending: [PendingSend] = []
    var limits: ChatLimits?
    /// The newest message is on screen.
    var atBottom = true
    /// The chat is on screen: its tab is selected and the app is in front.
    var visible = false
    /// Messages that arrived while the user was reading further up.
    var newBelow = 0
    /// Counts up whenever the list has to jump to the newest message.
    var scrollToken = 0
    var sheet: ChatSheetKind?
    var gifs: [GifFavourite] = []
    /// A link whose text names another address, waiting for the user's decision.
    var linkWarning: SafeLink?
    /// An address to hand to the system browser.
    var urlToOpen: String?
    var viewer: ChatImageSource?
    var notice: ChatNotice?
    var edit: EditTarget?
    /// The message whose actions are open.
    var actions: MessageActions?
    /// The id of the message the user is asked about deleting.
    var deleteAsk: String?
    /// The deletion is on its way to the engine.
    var deleting = false
    var announcement: ChatAnnouncement?
    /// The files chosen for the next message (FR-5.114).
    var attached: [AttachedFile] = []
    /// Why files cannot be shared here, asked when the attach menu opens.
    var filesUnavailable: FileSharingUnavailable?
    /// The card whose download waits for the confirmation.
    var downloadAsk: String?
    /// The downloaded program or script that waits for the warning before it opens.
    var openAsk: String?
    /// A downloaded file on its way to the system's viewer or save dialog.
    var fileRequest: FileRequest?
    var onMobileData = false
    /// What the quick row and the picker know about emoji.
    var emoji = EmojiLocal()
    /// The emoji picker, open for a reaction.
    var picker: EmojiPickerLocal?
    /// The message whose reactions are listed ("View reactions").
    var reactionsOf: String?
    /// Messages whose chips are all shown, past the first ten.
    var expandedChips: Set<String> = []
}

extension ChatLocal {
    /// The first page of a chat arrived.
    func loaded(_ page: ChatPage) -> ChatLocal {
        var next = self
        next.messages = merge(page.messages, messages)
        next.hasMore = page.hasMore
        next.loading = false
        next.loadFailed = false
        next.scrollToken += 1
        return next
    }

    /// An older page arrived; it goes in front of what is there.
    func prepended(_ page: ChatPage) -> ChatLocal {
        var next = self
        next.messages = merge(page.messages, messages)
        next.hasMore = page.hasMore
        next.loadingOlder = false
        next.pagedOlder = true
        return next
    }

    /// A message of somebody else arrived. It is appended; the list follows it only when the
    /// user is looking at the newest message, otherwise it is counted for the "New messages"
    /// pill.
    func received(_ message: ChatMessage) -> ChatLocal {
        if message.chat != chat || messages.contains(where: { $0.id == message.id }) { return self }
        let following = atBottom && visible
        var next = self
        next.messages.append(message)
        if following {
            next.scrollToken += 1
        } else if !message.blocked {
            next.newBelow += 1
        }
        return next
    }

    /// The user wants an own message sent: it is shown at once and the list jumps to it.
    func sending(_ send: PendingSend) -> ChatLocal {
        var next = self
        next.pending.append(send)
        next.scrollToken += 1
        next.newBelow = 0
        return next
    }

    /// An own message got out: it takes the place of its pending row.
    func sent(_ pendingId: Int64, _ message: ChatMessage) -> ChatLocal {
        var next = self
        next.pending.removeAll { $0.id == pendingId }
        next.messages = merge(messages, [message])
        next.scrollToken += 1
        return next
    }

    func sendFailed(_ pendingId: Int64, _ failure: SendFailure) -> ChatLocal {
        var next = self
        next.pending = pending.map { send in
            var changed = send
            if send.id == pendingId { changed.failure = failure }
            return changed
        }
        return next
    }

    /// The user scrolled; reaching the newest message puts the pill away.
    func scrolled(atBottom: Bool) -> ChatLocal {
        var next = self
        next.atBottom = atBottom
        if atBottom { next.newBelow = 0 }
        return next
    }

    // MARK: Changing own messages

    /// A message was edited or deleted, here or by its author elsewhere: it takes the place of
    /// the one with the same id. It is no new message, so the list does not move and nothing is
    /// counted. What was open about a message that is deleted now (its actions, the question, a
    /// reply to it, editing it) ends, and nothing of its text stays behind.
    func changed(_ message: ChatMessage) -> ChatLocal {
        guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return self }
        var next = self
        next.messages[index] = message
        guard message.deleted else { return next }
        if next.actions?.messageId == message.id { next.actions = nil }
        if next.picker?.messageId == message.id { next.picker = nil }
        if next.reactionsOf == message.id { next.reactionsOf = nil }
        if next.deleteAsk == message.id { next.deleteAsk = nil }
        if next.reply?.messageId == message.id { next.reply = nil }
        return next.edit?.messageId == message.id ? next.editEnded() : next
    }

    /// Editing `message` begins: its text goes into the message field and what was typed there
    /// is put aside. Replying and editing exclude each other.
    func editing(_ message: ChatMessage) -> ChatLocal {
        guard case .text(let text) = message.edit else { return self }
        var next = editEnded()
        next.edit = EditTarget(messageId: message.id, original: text, putAside: next.draft, putAsideCursor: next.cursor)
        next.draft = text
        next.cursor = text.utf16.count
        next.reply = nil
        next.mentions = []
        next.actions = nil
        return next
    }

    /// Editing ends, saved or given up: the field shows again what was typed before it began.
    func editEnded() -> ChatLocal {
        guard let target = edit else { return self }
        var next = self
        next.edit = nil
        next.draft = target.putAside
        next.cursor = target.putAsideCursor
        next.mentions = []
        return next
    }
}

extension ChatMessage {
    /// A deleted message offers nothing: no reply, no edit, no delete.
    var hasActions: Bool { !deleted }

    var canDelete: Bool { own && !deleted }
}

/// What "Edit" is for `message` at `nowMs`. Editing is possible for `windowMs` after the
/// message was sent (24 hours); after that it is not offered any more, and it never is on
/// messages of other people. Nil while the server's rules are not known yet.
func editAction(_ message: ChatMessage, nowMs: Int64, windowMs: Int64?) -> EditAction {
    guard message.own, !message.deleted, let windowMs else { return .hidden }
    if nowMs - message.sentAtMs >= windowMs { return .hidden }
    switch message.edit {
    case .text: return .offered
    case .unsupported: return .unsupported
    case .notOffered: return .hidden
    }
}

/// `older` followed by `newer`, every id once; the first occurrence wins.
func merge(_ older: [ChatMessage], _ newer: [ChatMessage]) -> [ChatMessage] {
    var seen = Set<String>()
    return (older + newer).filter { seen.insert($0.id).inserted }
}

// MARK: Rows

/// A day of the calendar, without a time.
struct ChatDay: Hashable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on in the calendar's time zone.
    init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    /// The day before this one.
    func previous(calendar: Calendar) -> ChatDay? {
        guard let start = date(calendar: calendar),
              let before = calendar.date(byAdding: .day, value: -1, to: start)
        else { return nil }
        return ChatDay(before, calendar: calendar)
    }

    /// Noon of this day, which no daylight saving change moves to another day.
    func date(calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}

/// What a reply shows of the message it answers once that one was edited or deleted. The reply
/// carries the words it quoted inside itself; they are not shown any more.
enum ReplyOriginal: Equatable {
    case deleted
    /// `snippet` is the start of the current text; empty for a message without text.
    case edited(snippet: String)
}

/// One message of the chat list. `showHeader` is false for a message that continues the group
/// of the one above it; `editing` marks the message whose text is in the message field;
/// `original` is set for a reply to a message that was edited or deleted since.
struct MessageRow: Equatable {
    let message: ChatMessage
    let showHeader: Bool
    var editing = false
    var original: ReplyOriginal?
    /// The reaction chips under the message; nil when it has none.
    var reactions: ReactionRow?
    /// A reaction can be added now: the message takes them and the server is connected.
    var canReact = false
}

/// One row of the chat list. `id` is stable, so the list keeps its place when rows are added.
enum ChatRow: Equatable, Identifiable {
    case day(ChatDay)
    case message(MessageRow)
    case pending(PendingSend, showHeader: Bool)
    case hint(UnsupportedHint)

    var id: String {
        switch self {
        case .day(let day): "day-\(day.year)-\(day.month)-\(day.day)"
        case .message(let row): "message-\(row.message.id)"
        case .pending(let send, _): "pending-\(send.id)"
        case .hint(let hint): "hint-\(hint.id)"
        }
    }
}

/// The rows of a chat, oldest first: a separator before the first message of each day, the
/// messages (those of blocked people are left out), the own messages still on their way, and
/// the calm hints for things this app cannot show. `editingId` is the message being edited.
func chatRows(
    messages: [ChatMessage],
    pending: [PendingSend],
    hints: [UnsupportedHint],
    calendar: Calendar,
    editingId: String? = nil,
    emojiNames: [String: String] = [:],
    expandedChips: Set<String> = [],
    connected: Bool = true
) -> [ChatRow] {
    var rows: [ChatRow] = []
    // An edited or deleted message keeps the keys of what replies quoted from it before.
    var changed: [String: ChatMessage] = [:]
    for message in messages {
        for key in message.quoteKeys { changed[key] = message }
    }
    var previous: ChatMessage?
    for message in messages where !message.blocked {
        let day = message.day(calendar)
        let newDay = previous.map { $0.day(calendar) != day } ?? true
        if newDay { rows.append(.day(day)) }
        var grouped = false
        if let previous, !newDay {
            grouped = previous.sameSender(message) && message.sentAtMs - previous.sentAtMs <= groupGapMs
        }
        let original = message.replyKey.flatMap { changed[$0] }.map { original -> ReplyOriginal in
            original.deleted ? .deleted : .edited(snippet: original.quote.snippet)
        }
        rows.append(.message(MessageRow(
            message: message,
            showHeader: !grouped,
            editing: message.id == editingId,
            original: original,
            reactions: reactionRow(message, names: emojiNames, expanded: expandedChips.contains(message.id), connected: connected),
            canReact: connected && message.canReact
        )))
        previous = message
    }
    for (index, send) in pending.enumerated() {
        rows.append(.pending(send, showHeader: index == 0 && previous?.own != true))
    }
    rows += hints.map(ChatRow.hint)
    return rows
}

private extension ChatMessage {
    func day(_ calendar: Calendar) -> ChatDay {
        ChatDay(Date(timeIntervalSince1970: Double(sentAtMs) / 1000), calendar: calendar)
    }

    func sameSender(_ other: ChatMessage) -> Bool {
        own == other.own && senderName == other.senderName && senderCertHash == other.senderCertHash
    }
}

/// How a day separator names its day.
enum DayLabel: Equatable {
    case today
    case yesterday
    case date(ChatDay)
}

func dayLabel(_ day: ChatDay, today: ChatDay, calendar: Calendar) -> DayLabel {
    if day == today { return .today }
    if day == today.previous(calendar: calendar) { return .yesterday }
    return .date(day)
}

// MARK: Writing

private let atSign: UInt16 = 0x40

private func isWhitespace(_ unit: UInt16) -> Bool {
    Unicode.Scalar(unit).map { $0.properties.isWhitespace } ?? false
}

/// What was typed after the `@` the cursor is in, or nil when the cursor is not in a mention.
/// A mention starts at the beginning of the text or after a blank, so mail addresses do not
/// open the list. `cursor` counts UTF-16 units.
func mentionQuery(_ text: String, cursor: Int) -> String? {
    let units = Array(text.utf16)
    let end = min(max(cursor, 0), units.count)
    var start = end
    while start > 0, !isWhitespace(units[start - 1]), units[start - 1] != atSign {
        start -= 1
    }
    if start == 0 || units[start - 1] != atSign { return nil }
    let at = start - 1
    if at > 0, !isWhitespace(units[at - 1]) { return nil }
    return String(decoding: units[start..<end], as: UTF16.self)
}

/// `text` with the mention under the cursor completed to `@name ` and the new cursor position.
func insertMention(_ text: String, cursor: Int, name: String) -> (text: String, cursor: Int) {
    let units = Array(text.utf16)
    let end = min(max(cursor, 0), units.count)
    guard let query = mentionQuery(text, cursor: end) else { return (text, end) }
    let at = end - query.utf16.count - 1
    let completed = String(decoding: units[..<at], as: UTF16.self) + "@" + name + " "
    return (completed + String(decoding: units[end...], as: UTF16.self), completed.utf16.count)
}

/// Where the cursor is after the user changed the field from `old` to `new`: behind the part
/// that changed. The field does not tell where its cursor is, but an edit happens at the cursor.
func cursorAfterEdit(old: String, new: String) -> Int {
    let before = Array(old.utf16)
    let after = Array(new.utf16)
    var prefix = 0
    while prefix < before.count, prefix < after.count, before[prefix] == after[prefix] {
        prefix += 1
    }
    var suffix = 0
    while suffix < before.count - prefix, suffix < after.count - prefix,
          before[before.count - 1 - suffix] == after[after.count - 1 - suffix] {
        suffix += 1
    }
    return after.count - suffix
}

/// How many characters are left, shown once the text gets close to the server's limit;
/// negative when it is over. Nil while there is room, or when the server has no limit.
func charactersLeft(_ text: String, limits: ChatLimits?) -> Int? {
    guard let limit = limits.map({ Int($0.text) }), limit > 0 else { return nil }
    let length = text.unicodeScalars.count
    return Double(length) >= Double(limit) * counterFrom ? limit - length : nil
}

func canSend(_ text: String, limits: ChatLimits?) -> Bool {
    !text.allSatisfy(\.isWhitespace) && canSave(text, limits: limits)
}

/// Whether an edit can be saved: within the server's limit, as a new message. No text at all is
/// allowed; it asks about deleting the message, or leaves a picture without its caption.
func canSave(_ text: String, limits: ChatLimits?) -> Bool {
    let limit = limits.map { Int($0.text) } ?? 0
    return limit <= 0 || text.unicodeScalars.count <= limit
}

// MARK: The screen

/// The sheet over the chat. At most one at a time.
enum ChatSheet: Equatable {
    case gifs([GifFavourite])
    /// What can be attached: pictures, and in a channel files (`files`); `filesUnavailable`
    /// says why they cannot be shared here.
    case imageSource(files: Bool, filesUnavailable: FileSharingUnavailable?, onMobileData: Bool)
    /// The confirmation before a download (FR-5.112).
    case downloadFile(FileCard, onMobileData: Bool)
    /// The warning once more before a downloaded program or script opens.
    case openRiskyFile(FileCard)
    case linkWarning(SafeLink)
    /// What can be done with the message: react with an emoji of the quick row (`quick`, empty
    /// when it cannot get a reaction now), reply, and for an own one edit and delete.
    case messageActions(ChatMessage, edit: EditAction, quick: [QuickEmoji])
    /// The emoji picker for a reaction to `message`: search `results` of `query` (nil without
    /// a search), "Recently used", the categories of `catalog` (nil while it is read) and every
    /// emoji in skin tone `tone`.
    case emojiPicker(message: ChatMessage, query: String, results: [EmojiInfo]?, recent: [EmojiInfo], catalog: EmojiCatalog?, tone: Int, toneNames: [String])
    /// Who reacted to `message` with which emoji.
    case reactions(ChatMessage, names: [String: String])
    /// The question before the message is deleted; `busy` while the deletion is on its way.
    case deleteMessage(ChatMessage, busy: Bool)
}

/// The other person of a private conversation; `online` while they are on the server.
struct ChatPeer: Equatable {
    let online: Bool
}

/// The chat screen as a value.
struct ChatUiState: Equatable {
    let chat: ChatId
    /// The channel's name, or the other person's in a private conversation; untrusted text.
    let title: String
    let people: Int
    let serverName: String
    /// The user's own name, for the messages that are still on their way.
    let selfName: String
    let rows: [ChatRow]
    let loading: Bool
    let loadingOlder: Bool
    let loadFailed: Bool
    /// Older messages can still be read from the phone's history.
    let hasMore: Bool
    /// The oldest message kept on the phone is in the list, after reading back.
    let historyStart: Bool
    let draft: String
    let charactersLeft: Int?
    /// While a message is being edited: whether the edit can be saved.
    let canSend: Bool
    let reply: ReplyTarget?
    /// The message being edited; the message field then holds its text.
    let edit: EditTarget?
    let announcement: ChatAnnouncement?
    let mentions: [MentionCandidate]
    let newMessages: Int
    let scrollToken: Int
    let sheet: ChatSheet?
    let viewer: ChatImageSource?
    let urlToOpen: String?
    let notice: ChatNotice?
    let attached: [AttachedFile]
    let fileRequest: FileRequest?
    let onMobileData: Bool
    /// Set for a private conversation, nil for a channel's chat.
    var peer: ChatPeer?

    /// Nothing was ever written here, and nothing is on its way.
    var empty: Bool { !loading && !loadFailed && rows.isEmpty }
}

/// The chat of the channel the user is in, or nil while no server is shown or the user's
/// channel is unknown.
func currentChannelChat(_ session: SessionState) -> ChatId? {
    guard session.showsServer, let channelId = session.server?.selfChannelId else { return nil }
    return .channel(channelId: channelId)
}

/// The Chat tab: the chat of the channel the user is in. Nil while no server is shown or the
/// user's channel is unknown.
func chatUiState(session: SessionState, local: ChatLocal, serverName: String, calendar: Calendar) -> ChatUiState? {
    guard let server = session.server, let chat = currentChannelChat(session), local.chat == chat,
          let channelId = server.selfChannelId
    else { return nil }
    return chatUiState(
        chat: chat,
        local: local,
        session: session,
        server: server,
        title: server.channels[channelId]?.name ?? "",
        people: server.people.values.filter { $0.channelId == channelId && !$0.isHiddenBot }.count,
        serverName: serverName,
        calendar: calendar,
        peer: nil
    )
}

/// A private conversation: the chat with one person, named `peerName`. Nil while no server is
/// shown or `local` is not (yet) about `chat`.
func conversationUiState(
    session: SessionState,
    local: ChatLocal,
    chat: ChatId?,
    peerName: String,
    peerOnline: Bool,
    serverName: String,
    calendar: Calendar
) -> ChatUiState? {
    guard session.showsServer, let server = session.server, let chat, local.chat == chat else { return nil }
    if case .channel = chat { return nil }
    return chatUiState(
        chat: chat,
        local: local,
        session: session,
        server: server,
        title: peerName,
        people: 2,
        serverName: serverName,
        calendar: calendar,
        peer: ChatPeer(online: peerOnline)
    )
}

private func chatUiState(
    chat: ChatId,
    local: ChatLocal,
    session: SessionState,
    server: ServerModel,
    title: String,
    people: Int,
    serverName: String,
    calendar: Calendar,
    peer: ChatPeer?
) -> ChatUiState {
    let sheet: ChatSheet?
    let connected = session.phase == .connected
    let tone = Int(session.appSettings?.emojiSkinTone ?? 0)
    let deleteAsk = local.deleteAsk.flatMap { id in local.messages.first { $0.id == id } }
    let actionsOf = local.actions.flatMap { open in local.messages.first { $0.id == open.messageId }.map { ($0, open.edit) } }
    if let link = local.linkWarning {
        sheet = .linkWarning(link)
    } else if let deleteAsk {
        sheet = .deleteMessage(deleteAsk, busy: local.deleting)
    } else if let actionsOf {
        sheet = .messageActions(actionsOf.0, edit: actionsOf.1, quick: quickRow(actionsOf.0, emoji: local.emoji, tone: tone, connected: connected))
    } else if let picker = local.picker, let message = local.messages.first(where: { $0.id == picker.messageId }) {
        sheet = .emojiPicker(
            message: message,
            query: picker.query,
            results: picker.results,
            recent: local.emoji.recent,
            catalog: local.emoji.catalog,
            tone: tone,
            toneNames: local.emoji.toneNames
        )
    } else if let message = local.reactionsOf.flatMap({ id in local.messages.first { $0.id == id } }) {
        sheet = .reactions(message, names: local.emoji.names)
    } else if let card = local.downloadAsk.flatMap({ local.messages.card($0) }) {
        sheet = .downloadFile(card, onMobileData: local.onMobileData)
    } else if let card = local.openAsk.flatMap({ local.messages.card($0) }) {
        sheet = .openRiskyFile(card)
    } else {
        switch local.sheet {
        case .gifs: sheet = .gifs(local.gifs)
        case .imageSource:
            sheet = .imageSource(files: chat.isChannel, filesUnavailable: local.filesUnavailable, onMobileData: local.onMobileData)
        case nil: sheet = nil
        }
    }
    let textSendable = canSend(local.draft, limits: local.limits)
    // Ready files can go without text; text that is too long holds them back.
    let sendable = local.filesReady
        ? local.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || textSendable
        : textSendable
    return ChatUiState(
        chat: chat,
        title: title,
        people: people,
        serverName: serverName,
        selfName: server.people[server.selfSession]?.name ?? "",
        rows: chatRows(
            messages: local.messages,
            pending: local.pending,
            hints: session.hints,
            calendar: calendar,
            editingId: local.edit?.messageId,
            emojiNames: local.emoji.names,
            expandedChips: local.expandedChips,
            connected: connected
        ),
        loading: local.loading,
        loadingOlder: local.loadingOlder,
        loadFailed: local.loadFailed,
        hasMore: local.hasMore,
        historyStart: local.pagedOlder && !local.hasMore,
        draft: local.draft,
        charactersLeft: charactersLeft(local.draft, limits: local.limits),
        canSend: local.edit.map { !$0.saving && canSave(local.draft, limits: local.limits) }
            ?? sendable,
        reply: local.reply,
        edit: local.edit,
        announcement: local.announcement,
        mentions: local.mentions,
        newMessages: local.newBelow,
        scrollToken: local.scrollToken,
        sheet: sheet,
        viewer: local.viewer,
        urlToOpen: local.urlToOpen,
        notice: local.notice,
        attached: local.attached,
        fileRequest: local.fileRequest,
        onMobileData: local.onMobileData,
        peer: peer
    )
}

/// The number on the Chat tab: unread messages of the current channel's chat, and nothing while
/// that tab is open.
func chatTabBadge(unread: [ChatId: Int], session: SessionState, chatTabOpen: Bool) -> Int {
    if chatTabOpen { return 0 }
    guard let chat = currentChannelChat(session) else { return 0 }
    return unread[chat] ?? 0
}
