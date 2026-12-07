// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.session.ChatRepository
import app.mumcord.mobile.session.ConnectionError
import app.mumcord.mobile.session.Outcome
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * What the user does in one chat: reading back, writing, replying, sending pictures and GIFs.
 * It follows [openChat] (the chat to show, or null) and [shown] (its screen is the one the user
 * looks at), so the same controller serves the channel chat and a private conversation.
 *
 * @param editWindowMs how long an own message can be edited, when a test shortens it; the
 *   product takes the time from the engine (24 hours).
 * @param keepDraft what was typed stays when another chat is opened. Right for the channel
 *   chat, which follows the user from channel to channel; a private conversation must not hand
 *   its text to the next person.
 */
class ChatController(
    private val chats: ChatRepository,
    openChat: Flow<ChatId?>,
    shown: Flow<Boolean>,
    private val scope: CoroutineScope,
    private val keepDraft: Boolean = true,
    private val now: () -> Long = System::currentTimeMillis,
    private val editWindowMs: () -> Long? = { null },
) {
    private val mutableLocal = MutableStateFlow(ChatLocal())
    val local: StateFlow<ChatLocal> = mutableLocal.asStateFlow()

    /** The app is in front; a chat behind the lock screen is not being read. */
    private val resumed = MutableStateFlow(false)
    private var pageJob: Job? = null
    private var mentionJob: Job? = null
    private var nextPendingId = 1L

    init {
        scope.launch { openChat.distinctUntilChanged().collect(::open) }
        scope.launch {
            chats.incoming.collect { message ->
                mutableLocal.update { it.received(message) }
                markSeen()
            }
        }
        scope.launch { chats.changed.collect { message -> mutableLocal.update { it.changed(message) } } }
        scope.launch {
            combine(shown, resumed) { tab, front -> tab && front }.distinctUntilChanged().collect { visible ->
                mutableLocal.update { it.copy(visible = visible) }
                syncOpenChat()
                markSeen()
            }
        }
        scope.launch { chats.unread.collect { markSeen() } }
    }

    private fun open(chat: ChatId?) {
        pageJob?.cancel()
        mentionJob?.cancel()
        mutableLocal.update { before ->
            // An edit belongs to the chat that is left; what was typed before it comes back.
            val it = before.editEnded()
            // What was typed is kept: joining another channel must not throw a text away.
            val keep = keepDraft || it.chat == chat
            ChatLocal(
                chat = chat,
                loading = chat != null,
                draft = if (keep) it.draft else "",
                cursor = if (keep) it.cursor else 0,
                draftRevision = if (keep) it.draftRevision else it.draftRevision + 1,
                visible = it.visible,
            )
        }
        syncOpenChat()
        if (chat == null) return
        pageJob = scope.launch {
            val page = chats.page(chat, before = null)
            mutableLocal.update {
                when {
                    it.chat != chat -> it
                    page is Outcome.Ok -> it.loaded(page.value)
                    else -> it.copy(loading = false, loadFailed = true)
                }
            }
            val limits = chats.limits()
            mutableLocal.update { if (it.chat == chat) it.copy(limits = limits) else it }
            markSeen()
        }
    }

    /** Reads the chat again after the first page could not be read. */
    fun reload() {
        val chat = mutableLocal.value.chat ?: return
        if (mutableLocal.value.loading) return
        open(chat)
    }

    /** Reads the next older page; called when the user gets close to the oldest message shown. */
    fun loadOlder() {
        val state = mutableLocal.value
        val chat = state.chat ?: return
        val oldest = state.messages.firstOrNull() ?: return
        if (!state.hasMore || state.loading || state.loadingOlder) return
        mutableLocal.update { it.copy(loadingOlder = true) }
        pageJob = scope.launch {
            val page = chats.page(chat, before = oldest.id)
            mutableLocal.update {
                when {
                    it.chat != chat -> it
                    page is Outcome.Ok -> it.prepended(page.value)
                    // Scrolling up again asks once more.
                    else -> it.copy(loadingOlder = false)
                }
            }
        }
    }

    // ----- seeing -----

    fun setResumed(front: Boolean) {
        resumed.value = front
    }

    /** The list reports whether the newest message is on screen. */
    fun setAtBottom(atBottom: Boolean) {
        if (mutableLocal.value.atBottom == atBottom) return
        mutableLocal.update { it.scrolled(atBottom) }
        markSeen()
    }

    /** The "New messages" pill: jump to the newest message. */
    fun scrollToNewest() = mutableLocal.update { it.copy(scrollToken = it.scrollToken + 1, newBelow = 0) }

    private fun syncOpenChat() {
        val state = mutableLocal.value
        chats.setOpenChat(this, state.chat.takeIf { state.visible })
    }

    /** Messages count as read once the newest one was on screen in front of the user. */
    private fun markSeen() {
        val state = mutableLocal.value
        val chat = state.chat ?: return
        if (!state.visible || !state.atBottom || state.loading) return
        if ((chats.unread.value[chat] ?: 0) == 0) return
        scope.launch { chats.markRead(chat) }
    }

    // ----- writing -----

    fun changeDraft(text: String, cursor: Int) {
        mutableLocal.update { it.copy(draft = text, cursor = cursor) }
        val query = mentionQuery(text, cursor)
        mentionJob?.cancel()
        if (query == null) {
            mutableLocal.update { it.copy(mentions = emptyList()) }
            return
        }
        mentionJob = scope.launch {
            val candidates = chats.mentionCandidates(query)
            mutableLocal.update { if (it.draft == text && it.cursor == cursor) it.copy(mentions = candidates) else it }
        }
    }

    fun pickMention(candidate: MentionCandidate) {
        mentionJob?.cancel()
        mutableLocal.update {
            val (text, cursor) = insertMention(it.draft, it.cursor, candidate.name)
            it.copy(draft = text, cursor = cursor, draftRevision = it.draftRevision + 1, mentions = emptyList())
        }
    }

    /** Replying and editing exclude each other: a reply ends an edit that was begun. */
    fun startReply(message: ChatMessage) {
        if (!message.hasActions()) return
        mutableLocal.update { it.editEnded().copy(reply = ReplyTarget(message.id, message.quote), actions = null) }
    }

    fun cancelReply() = mutableLocal.update { it.copy(reply = null) }

    /** Sends what was typed. The text leaves the field at once and stays visible until it is out. */
    fun send() {
        val state = mutableLocal.value
        if (state.edit != null) {
            save()
            return
        }
        if (state.chat == null || !canSend(state.draft, state.limits)) return
        mentionJob?.cancel()
        mutableLocal.update {
            it.copy(draft = "", cursor = 0, draftRevision = it.draftRevision + 1, reply = null, mentions = emptyList())
        }
        enqueue(PendingContent.Text(state.draft.trim(), state.reply?.quote))
    }

    /** A picture from the photo library or the camera. */
    fun sendImage(bytes: ByteArray, mime: String) {
        mutableLocal.update { it.copy(sheet = null) }
        enqueue(PendingContent.Image(bytes, mime))
    }

    /** The picture the user chose could not be read from the phone. */
    fun imageUnreadable() = mutableLocal.update { it.copy(sheet = null, notice = ChatNotice.ImageUnreadable) }

    fun sendGif(url: String) {
        mutableLocal.update { it.copy(sheet = null) }
        enqueue(PendingContent.Gif(url))
    }

    private fun enqueue(content: PendingContent) {
        val send = PendingSend(nextPendingId++, content)
        mutableLocal.update { it.sending(send) }
        deliver(send)
    }

    /** Tries a message that did not get out once more. */
    fun retry(pendingId: Long) {
        val send = mutableLocal.value.pending.firstOrNull { it.id == pendingId && it.failure != null } ?: return
        mutableLocal.update { state ->
            state.copy(pending = state.pending.map { if (it.id == pendingId) it.copy(failure = null) else it })
        }
        deliver(send)
    }

    /** Gives up on a message that did not get out. */
    fun discard(pendingId: Long) =
        mutableLocal.update { state -> state.copy(pending = state.pending.filterNot { it.id == pendingId && it.failure != null }) }

    private fun deliver(send: PendingSend) {
        val chat = mutableLocal.value.chat ?: return
        scope.launch {
            val result = when (val content = send.content) {
                is PendingContent.Text -> chats.send(chat, content.text, content.reply)
                is PendingContent.Image -> chats.sendImage(chat, content.bytes, content.mime)
                is PendingContent.Gif -> chats.sendGif(chat, content.url)
            }
            mutableLocal.update {
                when (result) {
                    is Outcome.Ok -> if (it.chat == chat) it.sent(send.id, result.value) else it
                    is Outcome.Failed -> it.sendFailed(send.id, result.error.toSendFailure())
                }
            }
        }
    }

    private fun ConnectionError.toSendFailure(): SendFailure = when (this) {
        ConnectionError.InvalidInput, ConnectionError.PermissionDenied -> SendFailure.Refused
        else -> SendFailure.NotSent
    }

    // ----- changing own messages -----

    private fun editWindow(state: ChatLocal): Long? = editWindowMs() ?: state.limits?.editWindowMs

    /** The actions of a message, asked for by holding it or with its "more" button. */
    fun openActions(message: ChatMessage) {
        if (!message.hasActions()) return
        mutableLocal.update { it.copy(actions = MessageActions(message.id, editAction(message, now(), editWindow(it)))) }
    }

    /** "Edit": the text of the message goes into the message field. */
    fun startEdit(messageId: String) = mutableLocal.update { state ->
        val message = state.messages.firstOrNull { it.id == messageId }
        // The time for editing may have run out while the actions were open.
        if (message != null && editAction(message, now(), editWindow(state)) == EditAction.Offered) {
            state.editing(message)
        } else {
            state.copy(actions = null)
        }
    }

    fun cancelEdit() = mutableLocal.update { if (it.edit?.saving == true) it else it.editEnded() }

    /**
     * "Save": the message gets the text of the field. Text that was not changed ends editing
     * without a word. No text at all would leave nothing of the message, which is a deletion and
     * asks first; a message with a picture keeps the picture and loses its caption.
     */
    private fun save() {
        val state = mutableLocal.value
        val chat = state.chat ?: return
        val edit = state.edit ?: return
        if (edit.saving || !canSave(state.draft, state.limits)) return
        val text = state.draft.trim()
        if (text == edit.original) {
            mutableLocal.update { it.editEnded() }
            return
        }
        mentionJob?.cancel()
        mutableLocal.update { it.copy(edit = edit.copy(saving = true), mentions = emptyList()) }
        scope.launch {
            val result = chats.edit(chat, edit.messageId, text)
            mutableLocal.update { state ->
                // Not when the message was deleted elsewhere meanwhile: editing ended with that.
                val editing = state.edit?.messageId == edit.messageId
                when {
                    result is Outcome.Ok -> state.changed(result.value)
                        .let { if (editing) it.editEnded() else it }
                        .copy(announcement = result.value.editAnnouncement())
                    !editing -> state
                    text.isEmpty() && result is Outcome.Failed && result.error == ConnectionError.InvalidInput ->
                        state.copy(edit = edit, deleteAsk = edit.messageId)
                    // The text stays in the field: nothing the user typed is lost.
                    else -> state.copy(edit = edit, notice = ChatNotice.ChangeFailed)
                }
            }
        }
    }

    private fun ChatMessage.editAnnouncement(): ChatAnnouncement? = when {
        pendingChange != null -> ChatAnnouncement.EditNotSent
        // Text that says the same as before changed nothing.
        editedAtMs == null -> null
        else -> ChatAnnouncement.Edited
    }

    /** "Delete": asks first, every time. */
    fun askDelete(messageId: String) = mutableLocal.update { it.copy(actions = null, deleteAsk = messageId) }

    /** The answer was no. An edit that led to the question goes on. */
    fun cancelDelete() = mutableLocal.update { if (it.deleting) it else it.copy(deleteAsk = null) }

    fun confirmDelete() {
        val state = mutableLocal.value
        val chat = state.chat ?: return
        val messageId = state.deleteAsk ?: return
        if (state.deleting) return
        mutableLocal.update { it.copy(deleting = true) }
        scope.launch {
            val result = chats.delete(chat, messageId)
            mutableLocal.update {
                val closed = it.copy(deleting = false, deleteAsk = null)
                when (result) {
                    is Outcome.Ok -> closed.changed(result.value).copy(
                        announcement = if (result.value.pendingChange == null) {
                            ChatAnnouncement.Deleted
                        } else {
                            ChatAnnouncement.NotDeletedYet
                        },
                    )
                    is Outcome.Failed -> closed.copy(notice = ChatNotice.DeleteFailed)
                }
            }
        }
    }

    /** "Try again" on a change that was not sent. */
    fun retryChange(messageId: String) = change { chat -> chats.retryChange(chat, messageId) }

    /** "Discard edit" and "Dismiss": the message shows what other people see. */
    fun discardChange(messageId: String) = change { chat -> chats.discardChange(chat, messageId) }

    private fun change(command: suspend (ChatId) -> Outcome<ChatMessage>) {
        val chat = mutableLocal.value.chat ?: return
        scope.launch {
            val result = command(chat)
            mutableLocal.update {
                when (result) {
                    is Outcome.Ok -> it.changed(result.value)
                    is Outcome.Failed -> it.copy(notice = ChatNotice.ChangeFailed)
                }
            }
        }
    }

    /** The screen reader was given the words. */
    fun announced() = mutableLocal.update { it.copy(announcement = null) }

    // ----- sheets, links, pictures -----

    fun openImageSources() = mutableLocal.update { it.copy(sheet = ChatSheetKind.ImageSource) }

    fun openGifs() {
        mutableLocal.update { it.copy(sheet = ChatSheetKind.Gifs) }
        refreshGifs()
    }

    private fun refreshGifs() {
        scope.launch {
            val favourites = chats.gifFavourites()
            mutableLocal.update { it.copy(gifs = favourites) }
        }
    }

    fun removeGif(url: String) {
        mutableLocal.update { state -> state.copy(gifs = state.gifs.filterNot { it.url == url }) }
        scope.launch {
            chats.removeGifFavourite(url)
            refreshGifs()
        }
    }

    /** Keeps a GIF of the chat as a favourite and says whether that worked. */
    fun addGif(url: String) {
        scope.launch {
            val added = chats.addGifFavourite(url)
            mutableLocal.update {
                it.copy(notice = if (added is Outcome.Ok) ChatNotice.GifSaved else ChatNotice.GifNotSaved)
            }
        }
    }

    fun dismissNotice() = mutableLocal.update { it.copy(notice = null) }

    /**
     * A link was tapped. It goes to the system browser; one whose text names another address
     * first shows where it really leads.
     */
    fun tapLink(link: SafeLink) = mutableLocal.update {
        if (link.misleading) it.copy(linkWarning = link) else it.copy(urlToOpen = link.url)
    }

    /** "×" on a preview card: it goes at once, and the engine remembers it with the message. */
    fun dismissPreview(message: ChatMessage, url: String) {
        mutableLocal.update { it.changed(message.copy(dismissedPreviews = message.dismissedPreviews + url)) }
        scope.launch { chats.dismissPreview(message.id, url) }
    }

    /** The user read the warning and wants to open the link anyway. */
    fun confirmLink() = mutableLocal.update { it.copy(urlToOpen = it.linkWarning?.url, linkWarning = null) }

    /** The address was handed to the system. */
    fun urlOpened() = mutableLocal.update { it.copy(urlToOpen = null) }

    fun openViewer(source: ChatImageSource) = mutableLocal.update { it.copy(viewer = source) }

    fun closeViewer() = mutableLocal.update { it.copy(viewer = null) }

    /** Closes whichever sheet is open. */
    fun dismissSheet() = mutableLocal.update {
        it.copy(sheet = null, linkWarning = null, actions = null, deleteAsk = it.deleteAsk.takeIf { _ -> it.deleting })
    }
}
