// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.session.isHiddenBot
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatLimits
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.ChatPage
import app.mumcord.mobile.bridge.EditOffer
import app.mumcord.mobile.bridge.EmojiCatalog
import app.mumcord.mobile.bridge.EmojiInfo
import app.mumcord.mobile.bridge.FileCard
import app.mumcord.mobile.bridge.FileSharingUnavailable
import app.mumcord.mobile.bridge.GifFavourite
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.ReplyQuote
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.session.ConnectionPhase
import app.mumcord.mobile.session.ServerModel
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.UnsupportedHint
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Consecutive messages of one sender within this time share one avatar and name, as on desktop. */
const val GROUP_GAP_MS = 5 * 60 * 1000L

/** The counter appears once this share of the text limit is used. */
private const val COUNTER_FROM = 0.9

/** The message a reply is being written to. */
data class ReplyTarget(val messageId: String, val quote: ReplyQuote)

/** What a message that is on its way, or did not get out, consists of. */
sealed interface PendingContent {
    data class Text(val text: String, val reply: ReplyQuote?) : PendingContent

    /** A picture from the photo library or the camera, in its original encoding. */
    class Image(val bytes: ByteArray, val mime: String) : PendingContent

    data class Gif(val url: String) : PendingContent
}

enum class SendFailure {
    /** It did not get out; trying again may work. */
    NotSent,

    /** The server or the size rules refuse it; trying again cannot work. */
    Refused,
}

/** An own message that is being sent ([failure] null) or could not be sent. */
data class PendingSend(val id: Long, val content: PendingContent, val failure: SendFailure? = null)

/** An image of a message, as the image loader is asked for it. */
sealed interface ChatImageSource {
    /** Sent inside the message; [width] and [height] are known before it is loaded. */
    data class Embedded(
        val chat: ChatId,
        val messageId: String,
        val imageId: String,
        val width: Int,
        val height: Int,
    ) : ChatImageSource

    /** On the web. [gif] marks one that can be kept as a GIF favourite. */
    data class Remote(val url: String, val gif: Boolean) : ChatImageSource
}

enum class ChatSheetKind { Gifs, ImageSource }

enum class ChatNotice {
    GifSaved,
    GifNotSaved,
    ImageUnreadable,
    ChangeFailed,
    DeleteFailed,
    TooManyFiles,
    FilesNotSent,
    DownloadNotStarted,
    FileGone,
    NoFileViewer,
    FileSaved,
    FileNotSaved,
    ReactionFailed,
    ReactionMessageFull,
    ReactionPersonFull,
}

/** The own message whose text is in the message field for editing. */
data class EditTarget(
    val messageId: String,
    /** The text that was loaded into the field; saving it unchanged changes nothing. */
    val original: String,
    /** What was typed before editing began; it comes back when editing ends. */
    val putAside: String,
    val putAsideCursor: Int,
    /** The edit is on its way to the engine. */
    val saving: Boolean = false,
)

/** What "Edit" is on a message when its actions are opened. */
enum class EditAction {
    /** Not offered: not an own message, nothing to edit, or sent too long ago. */
    Hidden,

    /** Shown without function: the message field cannot express what the message holds. */
    Unsupported,
    Offered,
}

/** The actions of one message, as they were when the user asked for them. */
data class MessageActions(val messageId: String, val edit: EditAction)

/** What the user just did to an own message, said to a screen reader. */
enum class ChatAnnouncement { Edited, Deleted, EditNotSent, NotDeletedYet, ReactionAdded, ReactionRemoved }

/**
 * Everything the chat screen remembers about the chat that is open. It is replaced when
 * another chat opens, except for what the user typed.
 */
data class ChatLocal(
    val chat: ChatId? = null,
    /** Oldest first, every id once. */
    val messages: List<ChatMessage> = emptyList(),
    val hasMore: Boolean = false,
    /** An older page was read, so the list says where the history begins. */
    val pagedOlder: Boolean = false,
    /** The first page is being read. */
    val loading: Boolean = false,
    val loadingOlder: Boolean = false,
    val loadFailed: Boolean = false,
    val draft: String = "",
    /** Where the cursor is in [draft]; the `@` autocomplete looks at the word before it. */
    val cursor: Int = 0,
    /** Counts up whenever the app, not the user, changed [draft]; the field then takes it over. */
    val draftRevision: Int = 0,
    val reply: ReplyTarget? = null,
    val mentions: List<MentionCandidate> = emptyList(),
    val pending: List<PendingSend> = emptyList(),
    val limits: ChatLimits? = null,
    /** The newest message is on screen. */
    val atBottom: Boolean = true,
    /** The chat is on screen: its tab is selected and the app is in front. */
    val visible: Boolean = false,
    /** Messages that arrived while the user was reading further up. */
    val newBelow: Int = 0,
    /** Counts up whenever the list has to jump to the newest message. */
    val scrollToken: Int = 0,
    val sheet: ChatSheetKind? = null,
    val gifs: List<GifFavourite> = emptyList(),
    /** A link whose text names another address, waiting for the user's decision. */
    val linkWarning: SafeLink? = null,
    /** An address to hand to the system browser. */
    val urlToOpen: String? = null,
    val viewer: ChatImageSource? = null,
    val notice: ChatNotice? = null,
    val edit: EditTarget? = null,
    /** The message whose actions are open. */
    val actions: MessageActions? = null,
    /** The id of the message the user is asked about deleting. */
    val deleteAsk: String? = null,
    /** The deletion is on its way to the engine. */
    val deleting: Boolean = false,
    val announcement: ChatAnnouncement? = null,
    /** Files chosen for the message field (channels only). */
    val attached: List<AttachedFile> = emptyList(),
    /** Why files cannot be shared here, as last asked when the attach menu opened. */
    val filesUnavailable: FileSharingUnavailable? = null,
    /** The share id of the card whose download the user is asked to confirm. */
    val downloadAsk: String? = null,
    /** The share id of a downloaded program or script the user wants to open: the warning first. */
    val openAsk: String? = null,
    /** A downloaded file to hand to the system. */
    val fileRequest: FileRequest? = null,
    /** The phone is on mobile data: sizes come with a note. */
    val onMobileData: Boolean = false,
    /** The emoji of the quick row and the picker, read when they first open. */
    val emoji: EmojiLocal = EmojiLocal(),
    /** The emoji picker, open for a reaction. */
    val picker: EmojiPickerLocal? = null,
    /** The id of the message whose "View reactions" sheet is open. */
    val reactionsOf: String? = null,
    /** The messages whose chips beyond the first ten are shown. */
    val expandedChips: Set<String> = emptySet(),
)

/** The first page of a chat arrived. */
fun ChatLocal.loaded(page: ChatPage): ChatLocal =
    copy(
        messages = merge(page.messages, messages),
        hasMore = page.hasMore,
        loading = false,
        loadFailed = false,
        scrollToken = scrollToken + 1,
    )

/** An older page arrived; it goes in front of what is there. */
fun ChatLocal.prepended(page: ChatPage): ChatLocal =
    copy(messages = merge(page.messages, messages), hasMore = page.hasMore, loadingOlder = false, pagedOlder = true)

/**
 * A message of somebody else arrived. It is appended; the list follows it only when the user
 * is looking at the newest message, otherwise it is counted for the "New messages" pill.
 */
fun ChatLocal.received(message: ChatMessage): ChatLocal {
    if (message.chat != chat || messages.any { it.id == message.id }) return this
    val following = atBottom && visible
    return copy(
        messages = messages + message,
        scrollToken = if (following) scrollToken + 1 else scrollToken,
        newBelow = if (following || message.blocked) newBelow else newBelow + 1,
    )
}

/** The user wants an own message sent: it is shown at once and the list jumps to it. */
fun ChatLocal.sending(send: PendingSend): ChatLocal =
    copy(pending = pending + send, scrollToken = scrollToken + 1, newBelow = 0)

/** An own message got out: it takes the place of its pending row. */
fun ChatLocal.sent(pendingId: Long, message: ChatMessage): ChatLocal =
    copy(
        pending = pending.filterNot { it.id == pendingId },
        messages = merge(messages, listOf(message)),
        scrollToken = scrollToken + 1,
    )

fun ChatLocal.sendFailed(pendingId: Long, failure: SendFailure): ChatLocal =
    copy(pending = pending.map { if (it.id == pendingId) it.copy(failure = failure) else it })

// ----- changing own messages -----

/** A deleted message offers nothing: no reply, no edit, no delete. */
fun ChatMessage.hasActions(): Boolean = !deleted

fun ChatMessage.canDelete(): Boolean = own && !deleted

/**
 * What "Edit" is for [message] at [nowMs]. Editing is possible for [windowMs] after the message
 * was sent (24 hours); after that it is not offered any more, and it never is on messages of
 * other people. Null while the server's rules are not known yet.
 */
fun editAction(message: ChatMessage, nowMs: Long, windowMs: Long?): EditAction {
    if (!message.own || message.deleted || windowMs == null) return EditAction.Hidden
    if (nowMs - message.sentAtMs >= windowMs) return EditAction.Hidden
    return when (message.edit) {
        is EditOffer.Text -> EditAction.Offered
        EditOffer.Unsupported -> EditAction.Unsupported
        EditOffer.NotOffered -> EditAction.Hidden
    }
}

/**
 * A message was edited or deleted, here or by its author elsewhere: it takes the place of the
 * one with the same id. It is no new message, so the list does not move and nothing is counted.
 * What was open about a message that is deleted now (its actions, the question, a reply to it,
 * editing it) ends, and nothing of its text stays behind.
 */
fun ChatLocal.changed(message: ChatMessage): ChatLocal {
    if (messages.none { it.id == message.id }) return this
    val replaced = copy(messages = messages.map { if (it.id == message.id) message else it })
    if (!message.deleted) return replaced
    val closed = replaced.copy(
        actions = actions?.takeUnless { it.messageId == message.id },
        picker = picker?.takeUnless { it.messageId == message.id },
        reactionsOf = reactionsOf.takeUnless { it == message.id },
        deleteAsk = deleteAsk.takeUnless { it == message.id },
        reply = reply?.takeUnless { it.messageId == message.id },
    )
    return if (edit?.messageId == message.id) closed.editEnded() else closed
}

/**
 * Editing [message] begins: its text goes into the message field and what was typed there is
 * put aside. Replying and editing exclude each other.
 */
fun ChatLocal.editing(message: ChatMessage): ChatLocal {
    val text = (message.edit as? EditOffer.Text)?.text ?: return this
    val before = editEnded()
    return before.copy(
        edit = EditTarget(message.id, text, putAside = before.draft, putAsideCursor = before.cursor),
        draft = text,
        cursor = text.length,
        draftRevision = before.draftRevision + 1,
        reply = null,
        mentions = emptyList(),
        actions = null,
    )
}

/** Editing ends, saved or given up: the field shows again what was typed before it began. */
fun ChatLocal.editEnded(): ChatLocal {
    val target = edit ?: return this
    return copy(
        edit = null,
        draft = target.putAside,
        cursor = target.putAsideCursor,
        draftRevision = draftRevision + 1,
        mentions = emptyList(),
    )
}

/** The user scrolled; reaching the newest message puts the pill away. */
fun ChatLocal.scrolled(atBottom: Boolean): ChatLocal =
    copy(atBottom = atBottom, newBelow = if (atBottom) 0 else newBelow)

/** [older] followed by [newer], every id once; the first occurrence wins. */
private fun merge(older: List<ChatMessage>, newer: List<ChatMessage>): List<ChatMessage> =
    (older + newer).distinctBy { it.id }

// ----- rows -----

/** One row of the chat list. [key] is stable, so the list keeps its place when rows are added. */
sealed interface ChatRow {
    val key: String

    data class Day(val day: LocalDate) : ChatRow {
        override val key = "day-$day"
    }

    /**
     * [showHeader] is false for a message that continues the group of the one above it;
     * [editing] marks the message whose text is in the message field; [original] is set for a
     * reply to a message that was edited or deleted since.
     */
    data class Message(
        val message: ChatMessage,
        val showHeader: Boolean,
        val editing: Boolean = false,
        val original: ReplyOriginal? = null,
        /** The reaction chips under the message; null when it has none. */
        val reactions: ReactionRow? = null,
    ) : ChatRow {
        override val key = "message-${message.id}"
    }

    data class Pending(val send: PendingSend, val showHeader: Boolean) : ChatRow {
        override val key = "pending-${send.id}"
    }

    data class Hint(val hint: UnsupportedHint) : ChatRow {
        override val key = "hint-${hint.id}"
    }
}

/**
 * What a reply shows of the message it answers once that one was edited or deleted. The reply
 * carries the words it quoted inside itself; they are not shown any more.
 */
sealed interface ReplyOriginal {
    data object Deleted : ReplyOriginal

    /** [snippet] is the start of the current text; empty for a message without text. */
    data class Edited(val snippet: String) : ReplyOriginal
}

/**
 * The rows of a chat, oldest first: a separator before the first message of each day, the
 * messages (those of blocked people are left out), the own messages still on their way, and
 * the calm hints for things this app cannot show. [editingId] is the message being edited.
 */
fun chatRows(
    messages: List<ChatMessage>,
    pending: List<PendingSend>,
    hints: List<UnsupportedHint>,
    zone: ZoneId,
    editingId: String? = null,
    emojiNames: Map<String, String> = emptyMap(),
    expandedChips: Set<String> = emptySet(),
    connected: Boolean = true,
): List<ChatRow> = buildList {
    // An edited or deleted message keeps the keys of what replies quoted from it before.
    val changed = buildMap { for (message in messages) message.quoteKeys.forEach { put(it, message) } }
    var previous: ChatMessage? = null
    for (message in messages) {
        if (message.blocked) continue
        val day = message.day(zone)
        val before = previous
        val newDay = before == null || before.day(zone) != day
        if (newDay) add(ChatRow.Day(day))
        val grouped = before != null && !newDay && before.sameSender(message) &&
            message.sentAtMs - before.sentAtMs <= GROUP_GAP_MS
        val original = message.replyKey?.let(changed::get)?.let {
            if (it.deleted) ReplyOriginal.Deleted else ReplyOriginal.Edited(it.quote.snippet)
        }
        add(
            ChatRow.Message(
                message,
                showHeader = !grouped,
                editing = message.id == editingId,
                original = original,
                reactions = reactionRow(message, emojiNames, message.id in expandedChips, connected),
            ),
        )
        previous = message
    }
    pending.forEachIndexed { index, send ->
        add(ChatRow.Pending(send, showHeader = index == 0 && previous?.own != true))
    }
    hints.forEach { add(ChatRow.Hint(it)) }
}

private fun ChatMessage.day(zone: ZoneId): LocalDate = Instant.ofEpochMilli(sentAtMs).atZone(zone).toLocalDate()

private fun ChatMessage.sameSender(other: ChatMessage): Boolean =
    own == other.own && senderName == other.senderName && senderCertHash == other.senderCertHash

/** How a day separator names its day. */
sealed interface DayLabel {
    data object Today : DayLabel

    data object Yesterday : DayLabel

    data class Date(val day: LocalDate) : DayLabel
}

fun dayLabel(day: LocalDate, today: LocalDate): DayLabel = when (day) {
    today -> DayLabel.Today
    today.minusDays(1) -> DayLabel.Yesterday
    else -> DayLabel.Date(day)
}

// ----- writing -----

/**
 * What was typed after the `@` the cursor is in, or null when the cursor is not in a mention.
 * A mention starts at the beginning of the text or after a blank, so mail addresses do not
 * open the list.
 */
fun mentionQuery(text: String, cursor: Int): String? {
    val end = cursor.coerceIn(0, text.length)
    var start = end
    while (start > 0 && !text[start - 1].isWhitespace() && text[start - 1] != '@') start--
    if (start == 0 || text[start - 1] != '@') return null
    val at = start - 1
    if (at > 0 && !text[at - 1].isWhitespace()) return null
    return text.substring(start, end)
}

/** [text] with the mention under the cursor completed to `@name ` and the new cursor position. */
fun insertMention(text: String, cursor: Int, name: String): Pair<String, Int> {
    val end = cursor.coerceIn(0, text.length)
    val query = mentionQuery(text, end) ?: return text to end
    val at = end - query.length - 1
    val completed = text.substring(0, at) + "@" + name + " "
    return completed + text.substring(end) to completed.length
}

/**
 * How many characters are left, shown once the text gets close to the server's limit; negative
 * when it is over. Null while there is room, or when the server has no limit.
 */
fun charactersLeft(text: String, limits: ChatLimits?): Int? {
    val limit = limits?.text?.toInt() ?: return null
    if (limit <= 0) return null
    val length = text.codePointCount(0, text.length)
    return (limit - length).takeIf { length >= limit * COUNTER_FROM }
}

fun canSend(text: String, limits: ChatLimits?): Boolean = text.isNotBlank() && canSave(text, limits)

/**
 * Whether an edit can be saved: within the server's limit, as a new message. No text at all is
 * allowed; it asks about deleting the message, or leaves a picture without its caption.
 */
fun canSave(text: String, limits: ChatLimits?): Boolean {
    val limit = limits?.text?.toInt() ?: 0
    return limit <= 0 || text.codePointCount(0, text.length) <= limit
}

// ----- the screen -----

/** The sheet over the chat. At most one at a time. */
sealed interface ChatSheet {
    data class Gifs(val favourites: List<GifFavourite>) : ChatSheet

    /**
     * What can be attached: pictures, and in a channel files ([files]); [filesUnavailable]
     * disables those with its reason.
     */
    data class ImageSource(
        val files: Boolean = false,
        val filesUnavailable: FileSharingUnavailable? = null,
        val onMobileData: Boolean = false,
    ) : ChatSheet

    /** The confirmation before a download (FR-7.22); for a program or script the warning. */
    data class DownloadFile(val card: FileCard, val onMobileData: Boolean) : ChatSheet

    /** The warning once more before a downloaded program or script is opened (FR-7.29). */
    data class OpenRiskyFile(val card: FileCard) : ChatSheet

    data class LinkWarning(val link: SafeLink) : ChatSheet

    /**
     * What can be done with [message]: the quick row of reactions ([quick], empty when the
     * message cannot get one now), "View reactions", reply, and for an own one edit and delete.
     */
    data class MessageActions(
        val message: ChatMessage,
        val edit: EditAction,
        val quick: List<QuickEmoji> = emptyList(),
    ) : ChatSheet

    /**
     * The emoji picker for a reaction to [message] (FR-5.123): "Recently used" and the
     * categories, or the [results] of a search for [query]; every emoji with skin tone [tone].
     */
    data class EmojiPicker(
        val message: ChatMessage,
        val query: String,
        val results: List<EmojiInfo>?,
        val recent: List<EmojiInfo>,
        val catalog: EmojiCatalog?,
        val tone: Int,
        val toneNames: List<String>,
    ) : ChatSheet

    /** Who reacted to [message] with which emoji ("View reactions"). */
    data class Reactions(val message: ChatMessage, val names: Map<String, String>) : ChatSheet

    /** The question before [message] is deleted; [busy] while the deletion is on its way. */
    data class DeleteMessage(val message: ChatMessage, val busy: Boolean) : ChatSheet
}

/** An emoji of the quick row: with the skin tone, its name, and whether the user reacted with it. */
data class QuickEmoji(val emoji: String, val name: String, val own: Boolean, val blocked: ReactionBlock?)

/** The other person of a private conversation; [online] while they are on the server. */
data class ChatPeer(val online: Boolean)

/** The chat screen as a value. */
data class ChatUiState(
    val chat: ChatId,
    /** The channel's name, or the other person's in a private conversation; untrusted text. */
    val title: String,
    val people: Int,
    val serverName: String,
    /** The user's own name, for the messages that are still on their way. */
    val selfName: String,
    val rows: List<ChatRow>,
    val loading: Boolean,
    val loadingOlder: Boolean,
    val loadFailed: Boolean,
    /** Older messages can still be read from the phone's history. */
    val hasMore: Boolean,
    /** The oldest message kept on the phone is in the list, after reading back. */
    val historyStart: Boolean,
    val draft: String,
    val cursor: Int,
    val draftRevision: Int,
    val charactersLeft: Int?,
    /** While a message is being edited: whether the edit can be saved. */
    val canSend: Boolean,
    val reply: ReplyTarget?,
    /** The message being edited; the message field then holds its text. */
    val edit: EditTarget?,
    val announcement: ChatAnnouncement?,
    val mentions: List<MentionCandidate>,
    val newMessages: Int,
    val scrollToken: Int,
    val sheet: ChatSheet?,
    val viewer: ChatImageSource?,
    val urlToOpen: String?,
    val notice: ChatNotice?,
    /** Set for a private conversation, null for a channel's chat. */
    val peer: ChatPeer? = null,
    val attached: List<AttachedFile> = emptyList(),
    val fileRequest: FileRequest? = null,
    val onMobileData: Boolean = false,
    /** The server is connected: reactions can be added and taken back. */
    val connected: Boolean = true,
) {
    /** Nothing was ever written here, and nothing is on its way. */
    val empty: Boolean
        get() = !loading && !loadFailed && rows.isEmpty()
}

/**
 * The Chat tab: the chat of the channel the user is in. Null while no server is shown or the
 * user's channel is unknown.
 */
fun chatUiState(session: SessionState, local: ChatLocal, serverName: String, zone: ZoneId): ChatUiState? {
    val server = session.server?.takeIf { session.showsServer } ?: return null
    val channelId = server.selfChannelId ?: return null
    val chat = local.chat?.takeIf { it == ChatId.Channel(channelId) } ?: return null
    return chatUiState(
        chat = chat,
        local = local,
        session = session,
        server = server,
        title = server.channels[channelId]?.name.orEmpty(),
        people = server.people.values.count { it.channelId == channelId && !it.isHiddenBot },
        serverName = serverName,
        zone = zone,
        peer = null,
    )
}

/**
 * A private conversation: the chat with one person, named [peerName]. Null while no server is
 * shown or [local] is not (yet) about [chat].
 */
fun conversationUiState(
    session: SessionState,
    local: ChatLocal,
    chat: ChatId?,
    peerName: String,
    peerOnline: Boolean,
    serverName: String,
    zone: ZoneId,
): ChatUiState? {
    val server = session.server?.takeIf { session.showsServer } ?: return null
    if (chat == null || chat is ChatId.Channel || local.chat != chat) return null
    return chatUiState(
        chat = chat,
        local = local,
        session = session,
        server = server,
        title = peerName,
        people = 2,
        serverName = serverName,
        zone = zone,
        peer = ChatPeer(peerOnline),
    )
}

private fun chatUiState(
    chat: ChatId,
    local: ChatLocal,
    session: SessionState,
    server: ServerModel,
    title: String,
    people: Int,
    serverName: String,
    zone: ZoneId,
    peer: ChatPeer?,
): ChatUiState {
    val linkWarning = local.linkWarning
    val edit = local.edit
    val deleteAsk = local.deleteAsk?.let { id -> local.messages.firstOrNull { it.id == id } }
    val actionsOf = local.actions?.let { open -> local.messages.firstOrNull { it.id == open.messageId }?.to(open.edit) }
    val connected = session.phase == ConnectionPhase.Connected
    val tone = session.appSettings?.emojiSkinTone?.toInt() ?: 0
    val pickerOf = local.picker?.let { open -> local.messages.firstOrNull { it.id == open.messageId }?.to(open) }
    val reactionsOf = local.reactionsOf?.let { id -> local.messages.firstOrNull { it.id == id } }
    val downloadAsk = local.downloadAsk?.let { local.messages.cardOf(it) }
    val openAsk = local.openAsk?.let { local.messages.cardOf(it) }
    val filesReady = edit == null && local.attached.any { it.ready } && local.attached.none { it.phase == AttachPhase.Copying }
    return ChatUiState(
        chat = chat,
        title = title,
        people = people,
        serverName = serverName,
        selfName = server.people[server.selfSession]?.name.orEmpty(),
        rows = chatRows(
            local.messages,
            local.pending,
            session.hints,
            zone,
            edit?.messageId,
            local.emoji.names,
            local.expandedChips,
            connected,
        ),
        loading = local.loading,
        loadingOlder = local.loadingOlder,
        loadFailed = local.loadFailed,
        hasMore = local.hasMore,
        historyStart = local.pagedOlder && !local.hasMore,
        draft = local.draft,
        cursor = local.cursor,
        draftRevision = local.draftRevision,
        charactersLeft = charactersLeft(local.draft, local.limits),
        canSend = when {
            edit != null -> !edit.saving && canSave(local.draft, local.limits)
            // Files go with or without text; text that is too long holds both back.
            filesReady -> local.draft.isBlank() || canSend(local.draft, local.limits)
            else -> canSend(local.draft, local.limits)
        },
        reply = local.reply,
        edit = edit,
        announcement = local.announcement,
        mentions = local.mentions,
        newMessages = local.newBelow,
        scrollToken = local.scrollToken,
        sheet = when {
            linkWarning != null -> ChatSheet.LinkWarning(linkWarning)
            deleteAsk != null -> ChatSheet.DeleteMessage(deleteAsk, local.deleting)
            pickerOf != null -> ChatSheet.EmojiPicker(
                message = pickerOf.first,
                query = pickerOf.second.query,
                results = pickerOf.second.results,
                recent = local.emoji.recent,
                catalog = local.emoji.catalog,
                tone = tone,
                toneNames = local.emoji.toneNames,
            )
            reactionsOf != null -> ChatSheet.Reactions(reactionsOf, local.emoji.names)
            actionsOf != null -> ChatSheet.MessageActions(
                actionsOf.first,
                actionsOf.second,
                quick = if (connected && actionsOf.first.canReact) quickRow(actionsOf.first, local.emoji, tone) else emptyList(),
            )
            local.sheet == ChatSheetKind.Gifs -> ChatSheet.Gifs(local.gifs)
            downloadAsk != null -> ChatSheet.DownloadFile(downloadAsk, local.onMobileData)
            openAsk != null -> ChatSheet.OpenRiskyFile(openAsk)
            local.sheet == ChatSheetKind.ImageSource -> ChatSheet.ImageSource(
                files = chat is ChatId.Channel,
                filesUnavailable = local.filesUnavailable,
                onMobileData = local.onMobileData,
            )
            else -> null
        },
        viewer = local.viewer,
        urlToOpen = local.urlToOpen,
        notice = local.notice,
        peer = peer,
        attached = local.attached,
        fileRequest = local.fileRequest,
        onMobileData = local.onMobileData,
        connected = connected,
    )
}

private fun quickRow(message: ChatMessage, emoji: EmojiLocal, tone: Int): List<QuickEmoji> =
    emoji.quick.map { info ->
        val toned = info.toned(tone)
        QuickEmoji(toned, emojiLabel(info, tone, emoji.toneNames), message.reactedWith(toned), reactionBlock(message.reactions, toned))
    }

/** The name of [info] with skin tone [tone], as the screen reader says it ("thumbs up: medium skin tone"). */
fun emojiLabel(info: EmojiInfo, tone: Int, toneNames: List<String>): String {
    val toneName = toneNames.getOrNull(tone - 1)
    return if (toneName != null && info.tones.isNotEmpty()) "${info.name}: $toneName" else info.name
}

/**
 * The number on the Chat tab: unread messages of the current channel's chat, and nothing while
 * that tab is open.
 */
fun chatTabBadge(unread: Map<ChatId, Int>, session: SessionState, chatTabOpen: Boolean): Int {
    if (chatTabOpen) return 0
    val channelId = session.server?.takeIf { session.showsServer }?.selfChannelId ?: return 0
    return unread[ChatId.Channel(channelId)] ?: 0
}
