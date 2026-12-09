// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.FileCard
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.session.ChatRepository
import app.mumcord.mobile.session.ConnectionError
import app.mumcord.mobile.session.EmojiData
import app.mumcord.mobile.session.Outcome
import app.mumcord.mobile.session.currentEmojiLanguage
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
 * @param copier copies a file the user picked into the app, before it is shared.
 * @param mobileData whether the phone is on mobile data; downloads and shares then say so.
 * @param emojiData the emoji of the picker and their names; [emojiDispatcher] reads them off
 *   the main thread, in the [language] of the app (its desktop code).
 */
class ChatController(
    private val chats: ChatRepository,
    openChat: Flow<ChatId?>,
    shown: Flow<Boolean>,
    private val scope: CoroutineScope,
    private val keepDraft: Boolean = true,
    private val now: () -> Long = System::currentTimeMillis,
    private val editWindowMs: () -> Long? = { null },
    private val copier: FileCopier = FileCopier { _, _ -> false },
    mobileData: Flow<Boolean> = flowOf(false),
    private val emojiData: EmojiData = EmojiData.Bridge,
    private val emojiDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val language: () -> String = ::currentEmojiLanguage,
) {
    private val mutableLocal = MutableStateFlow(ChatLocal())
    val local: StateFlow<ChatLocal> = mutableLocal.asStateFlow()

    /** The app is in front; a chat behind the lock screen is not being read. */
    private val resumed = MutableStateFlow(false)
    private var pageJob: Job? = null
    private var mentionJob: Job? = null
    private var emojiSearchJob: Job? = null
    private var nextPendingId = 1L
    private var nextFileKey = 1L

    init {
        scope.launch { openChat.distinctUntilChanged().collect(::open) }
        scope.launch {
            chats.incoming.collect { message ->
                mutableLocal.update { it.received(message) }
                markSeen()
            }
        }
        scope.launch { chats.changed.collect { message -> mutableLocal.update { it.changed(message) } } }
        // The bridge masks the messages with the changed content filter: read the chat again.
        scope.launch { chats.contentFilterChanges.collect { mutableLocal.value.chat?.let(::open) } }
        scope.launch {
            combine(shown, resumed) { tab, front -> tab && front }.distinctUntilChanged().collect { visible ->
                mutableLocal.update { it.copy(visible = visible) }
                syncOpenChat()
                markSeen()
            }
        }
        scope.launch { chats.unread.collect { markSeen() } }
        scope.launch { chats.fileCards.collect { card -> mutableLocal.update { it.fileCardChanged(card) } } }
        scope.launch { chats.fileChips.collect { chip -> mutableLocal.update { it.fileChipChanged(chip) } } }
        scope.launch { mobileData.distinctUntilChanged().collect { metered -> mutableLocal.update { it.copy(onMobileData = metered) } } }
        scope.launch {
            chats.reactions.collect { change -> mutableLocal.update { it.reactionsChanged(change.messageId, change.reactions) } }
        }
        // The chips are read out by the names of their emoji, in the app's language.
        scope.launch {
            mutableLocal.map { local -> local.messages.flatMapTo(HashSet()) { message -> message.reactions.map { it.emoji } } }
                .distinctUntilChanged()
                .collect(::nameEmoji)
        }
    }

    private fun open(chat: ChatId?) {
        pageJob?.cancel()
        mentionJob?.cancel()
        val left = mutableLocal.value.takeIf { it.chat != chat }?.attached.orEmpty()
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
                // Chosen files go with the chat: a share is posted to the channel it was meant for.
                attached = if (it.chat == chat) it.attached else emptyList(),
                onMobileData = it.onMobileData,
            )
        }
        dropChips(left)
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

    /**
     * Sends what was typed and the chosen files. The text leaves the field at once and stays
     * visible until it is out; the files leave it once their offers are posted.
     */
    fun send() {
        val state = mutableLocal.value
        if (state.edit != null) {
            save()
            return
        }
        val chat = state.chat ?: return
        val files = state.attached.filter { it.ready }.mapNotNull { it.chipId }
        val filesGo = files.isNotEmpty() && chat is ChatId.Channel && state.attached.none { it.phase == AttachPhase.Copying }
        val textGoes = canSend(state.draft, state.limits)
        // Text that is too long holds the files back too, so both go together or not at all.
        if (!textGoes && (!filesGo || state.draft.isNotBlank())) return
        if (filesGo) sendFiles(chat, files)
        if (!textGoes) return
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

    // ----- files -----

    /** The attach menu: pictures, and in a channel files, which may not be possible on this server. */
    fun openImageSources() {
        mutableLocal.update { it.copy(sheet = ChatSheetKind.ImageSource, filesUnavailable = null) }
        if (mutableLocal.value.chat !is ChatId.Channel) return
        scope.launch {
            val unavailable = chats.fileSharingUnavailable()
            if (unavailable is Outcome.Ok) mutableLocal.update { it.copy(filesUnavailable = unavailable.value) }
        }
    }

    /**
     * Files the user chose in a picker: each is copied into the app and becomes a chip of the
     * message field. More than [MAX_ATTACHED_FILES] are refused; one over 2 GB is refused at once.
     */
    fun filesPicked(files: List<PickedFile>) {
        if (files.isEmpty() || mutableLocal.value.chat !is ChatId.Channel) return
        val firstKey = nextFileKey
        nextFileKey += files.size
        var toCopy: List<Pair<Long, PickedFile>> = emptyList()
        mutableLocal.update {
            val (state, copies, tooMany) = it.copy(sheet = null).filesPicked(files, firstKey)
            toCopy = copies
            if (tooMany) state.copy(notice = ChatNotice.TooManyFiles) else state
        }
        for ((key, file) in toCopy) {
            scope.launch { attach(key, file) }
        }
    }

    private suspend fun attach(key: Long, file: PickedFile) {
        val target = chats.fileCopyTarget(file.name)
        val copied = target is Outcome.Ok && copier.copy(file.source, target.value)
        val chip = if (copied) (chats.addFileChip((target as Outcome.Ok).value) as? Outcome.Ok)?.value else null
        val removedMeanwhile = mutableLocal.value.attached.none { it.key == key }
        if (removedMeanwhile) {
            // The user took it out while it was copied: its copy goes with the chip.
            chip?.let { chats.removeFileChip(it.id) }
            return
        }
        mutableLocal.update { it.fileAttached(key, chip) }
    }

    /** Takes a chosen file out of the message field; the app's copy of it is deleted. */
    fun removeAttached(key: Long) {
        val file = mutableLocal.value.attached.firstOrNull { it.key == key } ?: return
        mutableLocal.update { state -> state.copy(attached = state.attached.filterNot { it.key == key }) }
        dropChips(listOf(file))
    }

    private fun dropChips(files: List<AttachedFile>) {
        val ids = files.mapNotNull { it.chipId }
        if (ids.isEmpty()) return
        scope.launch { ids.forEach { chats.removeFileChip(it) } }
    }

    private fun sendFiles(chat: ChatId, chipIds: List<ULong>) {
        scope.launch {
            when (val result = chats.sendFiles(chat, chipIds)) {
                is Outcome.Ok -> mutableLocal.update { state ->
                    if (state.chat != chat) return@update state
                    // A chip that was posted leaves the field even if its event comes later.
                    val posted = result.value
                    state.copy(
                        messages = (state.messages + posted).distinctBy { it.id },
                        scrollToken = state.scrollToken + 1,
                    )
                }
                is Outcome.Failed -> mutableLocal.update { it.copy(notice = ChatNotice.FilesNotSent) }
            }
        }
    }

    /** "Download" on a card: first the confirmation with name, size, sender and checksum. */
    fun askDownload(shareId: String) = mutableLocal.update { state ->
        if (state.messages.cardOf(shareId)?.canDownload() == true) state.copy(downloadAsk = shareId) else state
    }

    fun cancelDownloadAsk() = mutableLocal.update { it.copy(downloadAsk = null) }

    /** The user confirmed the download; nothing of the file was loaded before this. */
    fun confirmDownload() {
        val shareId = mutableLocal.value.downloadAsk ?: return
        mutableLocal.update { it.copy(downloadAsk = null) }
        scope.launch {
            if (chats.downloadFile(shareId) is Outcome.Failed) {
                mutableLocal.update { it.copy(notice = ChatNotice.DownloadNotStarted) }
            }
        }
    }

    /** "Cancel" of a waiting or running download. */
    fun cancelDownload(shareId: String) {
        scope.launch { chats.cancelDownload(shareId) }
    }

    /** "Stop sharing" on an own card: nobody can download the file any more. */
    fun stopSharing(shareId: String) {
        scope.launch { chats.stopSharing(shareId) }
    }

    /**
     * "Open" or "Save" on a downloaded and checked file. A program or script is opened only
     * after the warning once more ([confirmOpen]).
     */
    fun handOver(card: FileCard, kind: FileRequestKind) {
        if (kind == FileRequestKind.Open && card.risky) {
            mutableLocal.update { it.copy(openAsk = card.shareId) }
            return
        }
        scope.launch {
            when (val path = chats.downloadedFile(card.shareId)) {
                is Outcome.Ok -> mutableLocal.update { it.copy(fileRequest = FileRequest(kind, path.value, card.name, card.mime)) }
                is Outcome.Failed -> mutableLocal.update { it.copy(notice = ChatNotice.FileGone) }
            }
        }
    }

    /** "Open anyway" after the warning. */
    fun confirmOpen() {
        val card = mutableLocal.value.openAsk?.let { mutableLocal.value.messages.cardOf(it) }
        mutableLocal.update { it.copy(openAsk = null) }
        if (card == null) return
        scope.launch {
            when (val path = chats.downloadedFile(card.shareId)) {
                is Outcome.Ok -> mutableLocal.update {
                    it.copy(fileRequest = FileRequest(FileRequestKind.Open, path.value, card.name, card.mime))
                }
                is Outcome.Failed -> mutableLocal.update { it.copy(notice = ChatNotice.FileGone) }
            }
        }
    }

    /** The file went to the system; [notice] says how it ended, when there is something to say. */
    fun fileRequestDone(notice: ChatNotice? = null) =
        mutableLocal.update { it.copy(fileRequest = null, notice = notice ?: it.notice) }

    // ----- changing own messages -----

    private fun editWindow(state: ChatLocal): Long? = editWindowMs() ?: state.limits?.editWindowMs

    /** The actions of a message, asked for by holding it or with its "more" button. */
    fun openActions(message: ChatMessage) {
        if (!message.hasActions()) return
        mutableLocal.update { it.copy(actions = MessageActions(message.id, editAction(message, now(), editWindow(it)))) }
        if (message.canReact) loadPicks()
    }

    // ----- reactions -----

    private suspend fun names(emoji: Collection<String>, language: String): Map<String, String> =
        withContext(emojiDispatcher) { emoji.associateWith { emojiData.name(it, language) } }

    private suspend fun nameEmoji(emoji: Set<String>) {
        val language = language()
        val known = mutableLocal.value.emoji.takeIf { it.language == language }?.names.orEmpty()
        val missing = emoji - known.keys
        if (missing.isEmpty()) return
        val found = names(missing, language)
        mutableLocal.update { state ->
            val before = state.emoji.takeIf { it.language == language }?.names.orEmpty()
            state.copy(emoji = state.emoji.copy(language = language, names = before + found).forLanguage(language))
        }
    }

    /** What the emoji state keeps of another language goes when the app's language changed. */
    private fun EmojiLocal.forLanguage(language: String): EmojiLocal =
        if (this.language == language) this else EmojiLocal(language = language, names = names)

    /** Reads the quick row, "Recently used" and the names of the skin tones again. */
    private fun loadPicks() {
        val language = language()
        scope.launch {
            val picks = chats.emojiPicks(language) ?: return@launch
            val toneNames = withContext(emojiDispatcher) { emojiData.toneNames(language) }
            mutableLocal.update {
                val emoji = it.emoji.copy(language = language).let { e -> if (it.emoji.language == language) e else e.copy(catalog = null) }
                it.copy(emoji = emoji.copy(quick = picks.quick, recent = picks.recent, toneNames = toneNames))
            }
        }
    }

    /**
     * Adds the user's reaction [emoji] (with its skin tone) to the message [messageId], or takes
     * it back when it is there. Over a limit it says why instead (FR-27.43, FR-27.44).
     */
    fun react(messageId: String, emoji: String) {
        val message = mutableLocal.value.messages.firstOrNull { it.id == messageId } ?: return
        if (!message.canReact) return
        val add = !message.reactedWith(emoji)
        val block = if (add) reactionBlock(message.reactions, emoji) else null
        if (block != null) {
            val notice = if (block == ReactionBlock.MessageFull) ChatNotice.ReactionMessageFull else ChatNotice.ReactionPersonFull
            mutableLocal.update { it.copy(notice = notice) }
            return
        }
        mutableLocal.update { it.copy(actions = null, picker = null) }
        scope.launch {
            val result = chats.react(messageId, emoji, add)
            mutableLocal.update {
                when (result) {
                    is Outcome.Ok -> it.reactionsChanged(messageId, result.value).copy(
                        announcement = if (add) ChatAnnouncement.ReactionAdded else ChatAnnouncement.ReactionRemoved,
                    )
                    is Outcome.Failed -> it.copy(notice = ChatNotice.ReactionFailed)
                }
            }
        }
    }

    /** "More" in the quick row or the "+" chip: the emoji picker for a reaction to [messageId]. */
    fun openPicker(messageId: String) {
        val message = mutableLocal.value.messages.firstOrNull { it.id == messageId } ?: return
        if (!message.canReact) return
        emojiSearchJob?.cancel()
        mutableLocal.update { it.copy(actions = null, picker = EmojiPickerLocal(messageId)) }
        loadPicks()
        val language = language()
        if (mutableLocal.value.emoji.let { it.catalog != null && it.language == language }) return
        scope.launch {
            val catalog = withContext(emojiDispatcher) { emojiData.catalog(language) }
            mutableLocal.update { it.copy(emoji = it.emoji.forLanguage(language).copy(catalog = catalog)) }
        }
    }

    /** The search field of the picker; an empty search shows the categories again. */
    fun searchEmoji(query: String) {
        val picker = mutableLocal.value.picker ?: return
        emojiSearchJob?.cancel()
        mutableLocal.update { it.copy(picker = picker.copy(query = query, results = null)) }
        if (query.isBlank()) return
        val language = language()
        emojiSearchJob = scope.launch {
            val results = chats.searchEmoji(query, language)
            mutableLocal.update { state ->
                val open = state.picker
                if (open?.query == query) state.copy(picker = open.copy(results = results)) else state
            }
        }
    }

    /** The skin tone of every emoji, 0 (none) to 5; saved for the whole app. */
    fun setSkinTone(tone: Int) {
        scope.launch {
            if (chats.setSkinTone(tone) is Outcome.Failed) mutableLocal.update { it.copy(notice = ChatNotice.ReactionFailed) }
        }
    }

    /** "View reactions", or holding a chip: who reacted with which emoji. */
    fun openReactions(messageId: String) =
        mutableLocal.update { state ->
            if (state.messages.any { it.id == messageId && it.reactions.isNotEmpty() }) {
                state.copy(actions = null, reactionsOf = messageId)
            } else {
                state
            }
        }

    /** "+N" and "Show fewer" under a message with more than ten chips. */
    fun toggleChips(messageId: String) = mutableLocal.update {
        val expanded = if (messageId in it.expandedChips) it.expandedChips - messageId else it.expandedChips + messageId
        it.copy(expandedChips = expanded)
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
        it.copy(
            sheet = null,
            linkWarning = null,
            actions = null,
            picker = null,
            reactionsOf = null,
            deleteAsk = it.deleteAsk.takeIf { _ -> it.deleting },
            downloadAsk = null,
            openAsk = null,
        )
    }
}
