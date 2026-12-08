// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import Observation

/// What the user does in one chat: reading back, writing, replying, editing and deleting own
/// messages, sending pictures and GIFs, and sharing and downloading files in channels.
/// It is told which chat to show (`open`) and whether its screen is the one the user looks at
/// (`setShown`, `setResumed`), so the same controller serves the channel chat and a private
/// conversation.
///
/// An object of its own, apart from `AppModel`: only the chat views read it, so chat traffic
/// does not redraw the channel list.
@MainActor
@Observable
final class ChatController {
    private(set) var local = ChatLocal()
    /// Unread messages per chat; a chat without any is not in the map.
    private(set) var unread: [ChatId: Int] = [:]

    @ObservationIgnored private let chats: ChatStore
    /// What was typed stays when another chat is opened. Right for the channel chat, which
    /// follows the user from channel to channel; a private conversation must not hand its text
    /// to the next person.
    @ObservationIgnored private let keepDraft: Bool
    /// The time of the moment in milliseconds.
    @ObservationIgnored private let now: () -> Int64
    /// How long an own message can be edited, when a test shortens it; the product takes the
    /// time from the engine (24 hours).
    @ObservationIgnored private let editWindowMs: () -> Int64?
    /// Names this screen among the screens that show chats; see `ChatStore.setOpenChat`.
    @ObservationIgnored private let owner = UUID()
    /// The chat's screen is the one on top (its tab is selected).
    @ObservationIgnored private var shown = false
    /// The app is in front; a chat behind the lock screen is not being read.
    @ObservationIgnored private var resumed = false
    @ObservationIgnored private var pageTask: Task<Void, Never>?
    @ObservationIgnored private var mentionTask: Task<Void, Never>?
    @ObservationIgnored private var nextPendingId: Int64 = 1
    @ObservationIgnored private var nextFileKey: Int64 = 1
    @ObservationIgnored private let copier: FileCopier
    /// The background time asked for each running download, given back when it ends.
    @ObservationIgnored private var finishing: [String: BackgroundFinish] = [:]
    @ObservationIgnored private let backgroundFinish: @MainActor () -> BackgroundFinish?
    /// Where "Report" in the message's actions leads (FR-5.142); set by the app's model.
    @ObservationIgnored var reports: ReportController?
    /// The emoji data that needs no connection (catalog, names), read off the main thread.
    @ObservationIgnored private let emojiData: EmojiData
    /// The language of emoji names and the search.
    @ObservationIgnored private let emojiLanguage: () -> String
    @ObservationIgnored private var emojiSearchTask: Task<Void, Never>?

    init(
        chats: ChatStore,
        keepDraft: Bool = true,
        now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        editWindowMs: @escaping () -> Int64? = { nil },
        network: NetworkMonitor? = nil,
        copier: @escaping FileCopier = systemFileCopier,
        backgroundFinish: @escaping @MainActor () -> BackgroundFinish? = { BackgroundFinish.begin() },
        emojiData: EmojiData = BridgeEmojiData(),
        emojiLanguage: @escaping () -> String = currentEmojiLanguage
    ) {
        self.backgroundFinish = backgroundFinish
        self.emojiData = emojiData
        self.emojiLanguage = emojiLanguage
        self.chats = chats
        self.keepDraft = keepDraft
        self.now = now
        self.editWindowMs = editWindowMs
        self.copier = copier
        let fileChanges = chats.fileChanges()
        Task { [weak self] in
            for await change in fileChanges {
                guard let self else { return }
                switch change {
                case .card(let card):
                    self.local = self.local.fileCardChanged(card)
                    if !card.downloading, card.state != .checking { self.finishing.removeValue(forKey: card.shareId)?.end() }
                case .chip(let chip): self.local = self.local.fileChipChanged(chip)
                }
            }
        }
        if let statuses = network?.statuses() {
            Task { [weak self] in
                for await status in statuses {
                    guard let self else { return }
                    if self.local.onMobileData != status.metered { self.local.onMobileData = status.metered }
                }
            }
        }
        let incoming = chats.incoming()
        Task { [weak self] in
            for await message in incoming {
                guard let self else { return }
                self.local = self.local.received(message)
                self.nameChipEmoji()
                self.markSeen()
            }
        }
        let changed = chats.changed()
        Task { [weak self] in
            for await message in changed {
                guard let self else { return }
                self.local = self.local.changed(message)
                self.nameChipEmoji()
            }
        }
        let reactionChanges = chats.reactionChanges()
        Task { [weak self] in
            for await change in reactionChanges {
                guard let self else { return }
                self.local = self.local.reactionsChanged(change.messageId, change.reactions)
                self.nameChipEmoji()
            }
        }
        // The bridge masks the messages with the changed content filter: read the chat again.
        let filterChanges = chats.contentFilterChanges()
        Task { [weak self] in
            for await _ in filterChanges {
                guard let self else { return }
                if let chat = self.local.chat { self.load(chat) }
            }
        }
        let unreadStates = chats.unreadStates()
        Task { [weak self] in
            for await counts in unreadStates {
                guard let self else { return }
                self.unread = counts
                self.markSeen()
            }
        }
    }

    /// Shows `chat`, or none. Asking for the chat that is already open changes nothing.
    func open(_ chat: ChatId?) {
        if chat == local.chat { return }
        load(chat)
    }

    private func load(_ chat: ChatId?) {
        pageTask?.cancel()
        mentionTask?.cancel()
        // An edit belongs to the chat that is left; what was typed before it comes back.
        let before = local.editEnded()
        // What was typed is kept: joining another channel must not throw a text away.
        let keep = keepDraft || before.chat == chat
        var next = ChatLocal()
        next.chat = chat
        next.loading = chat != nil
        next.draft = keep ? before.draft : ""
        next.cursor = keep ? before.cursor : 0
        next.visible = local.visible
        next.onMobileData = local.onMobileData
        // What is known about emoji belongs to no chat.
        next.emoji = local.emoji
        // The chosen files belong to their channel: leaving it drops them and their copies.
        if before.chat == chat {
            next.attached = before.attached
        } else {
            dropChips(before.attached)
        }
        local = next
        syncOpenChat()
        guard let chat else { return }
        pageTask = Task { [weak self, chats] in
            let page = await chats.page(chat, before: nil)
            guard let self, !Task.isCancelled, self.local.chat == chat else { return }
            switch page {
            case .ok(let page):
                self.local = self.local.loaded(page)
                self.nameChipEmoji()
            case .failed:
                self.local.loading = false
                self.local.loadFailed = true
            }
            let limits = await chats.limits()
            guard !Task.isCancelled, self.local.chat == chat else { return }
            self.local.limits = limits
            self.markSeen()
        }
    }

    /// Reads the chat again after the first page could not be read.
    func reload() {
        guard let chat = local.chat, !local.loading else { return }
        load(chat)
    }

    /// Reads the next older page; called when the user gets close to the oldest message shown.
    func loadOlder() {
        guard let chat = local.chat, let oldest = local.messages.first else { return }
        if !local.hasMore || local.loading || local.loadingOlder { return }
        local.loadingOlder = true
        pageTask = Task { [weak self, chats] in
            let page = await chats.page(chat, before: oldest.id)
            guard let self, self.local.chat == chat else { return }
            switch page {
            case .ok(let page):
                self.local = self.local.prepended(page)
                self.nameChipEmoji()
            case .failed:
                // Scrolling up again asks once more.
                self.local.loadingOlder = false
            }
        }
    }

    // MARK: Seeing

    /// The chat's screen is the one the user looks at (its tab is selected), or not.
    func setShown(_ shown: Bool) {
        self.shown = shown
        updateVisible()
    }

    /// The app came to the front or left it.
    func setResumed(_ front: Bool) {
        resumed = front
        updateVisible()
    }

    private func updateVisible() {
        let visible = shown && resumed
        if local.visible == visible { return }
        local.visible = visible
        syncOpenChat()
        markSeen()
    }

    /// The list reports whether the newest message is on screen.
    func setAtBottom(_ atBottom: Bool) {
        if local.atBottom == atBottom { return }
        local = local.scrolled(atBottom: atBottom)
        markSeen()
    }

    /// The "New messages" pill: jump to the newest message.
    func scrollToNewest() {
        local.scrollToken += 1
        local.newBelow = 0
    }

    private func syncOpenChat() {
        chats.setOpenChat(owner: owner, chat: local.visible ? local.chat : nil)
    }

    /// Messages count as read once the newest one was on screen in front of the user.
    private func markSeen() {
        guard let chat = local.chat, local.visible, local.atBottom, !local.loading else { return }
        if (unread[chat] ?? 0) == 0 { return }
        Task { [chats] in await chats.markRead(chat) }
    }

    // MARK: Writing

    func changeDraft(_ text: String, cursor: Int) {
        local.draft = text
        local.cursor = cursor
        mentionTask?.cancel()
        guard let query = mentionQuery(text, cursor: cursor) else {
            if !local.mentions.isEmpty { local.mentions = [] }
            return
        }
        mentionTask = Task { [weak self, chats] in
            let candidates = await chats.mentionCandidates(query)
            guard let self, !Task.isCancelled, self.local.draft == text, self.local.cursor == cursor else { return }
            self.local.mentions = candidates
        }
    }

    func pickMention(_ candidate: MentionCandidate) {
        mentionTask?.cancel()
        let completed = insertMention(local.draft, cursor: local.cursor, name: candidate.name)
        local.draft = completed.text
        local.cursor = completed.cursor
        local.mentions = []
    }

    /// Replying and editing exclude each other: a reply ends an edit that was begun.
    func startReply(_ message: ChatMessage) {
        guard message.hasActions else { return }
        var next = local.editEnded()
        next.reply = ReplyTarget(messageId: message.id, quote: message.quote)
        next.actions = nil
        local = next
    }

    func cancelReply() {
        local.reply = nil
    }

    /// Sends what was typed. The text leaves the field at once and stays visible until it is out.
    func send() {
        if local.edit != nil {
            save()
            return
        }
        guard let chat = local.chat else { return }
        let files = local.filesReady && chat.isChannel ? local.attached.filter(\.ready).compactMap(\.chipId) : []
        let textGoes = canSend(local.draft, limits: local.limits)
        let blank = local.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Text that is too long holds the files back too, so both go together or not at all.
        if !textGoes && (files.isEmpty || !blank) { return }
        if !files.isEmpty { sendFiles(chat, chipIds: files) }
        guard textGoes else { return }
        mentionTask?.cancel()
        let text = local.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = local.reply?.quote
        local.draft = ""
        local.cursor = 0
        local.reply = nil
        local.mentions = []
        enqueue(.text(text, reply: reply))
    }

    /// A picture from the photo library or the camera.
    func sendImage(bytes: Data, mime: String) {
        local.sheet = nil
        enqueue(.image(bytes: bytes, mime: mime))
    }

    /// The picture the user chose could not be read from the phone.
    func imageUnreadable() {
        local.sheet = nil
        local.notice = .imageUnreadable
    }

    func sendGif(_ url: String) {
        local.sheet = nil
        enqueue(.gif(url: url))
    }

    private func enqueue(_ content: PendingContent) {
        let send = PendingSend(id: nextPendingId, content: content)
        nextPendingId += 1
        local = local.sending(send)
        deliver(send)
    }

    /// Tries a message that did not get out once more.
    func retry(_ pendingId: Int64) {
        guard let index = local.pending.firstIndex(where: { $0.id == pendingId && $0.failure != nil }) else { return }
        local.pending[index].failure = nil
        deliver(local.pending[index])
    }

    /// Gives up on a message that did not get out.
    func discard(_ pendingId: Int64) {
        local.pending.removeAll { $0.id == pendingId && $0.failure != nil }
    }

    private func deliver(_ send: PendingSend) {
        guard let chat = local.chat else { return }
        Task { [weak self, chats] in
            let result: Outcome<ChatMessage>
            switch send.content {
            case .text(let text, let reply):
                result = await chats.send(chat, text: text, replyTo: reply)
            case .image(let bytes, let mime):
                result = await chats.sendImage(chat, bytes: bytes, mime: mime)
            case .gif(let url):
                result = await chats.sendGif(chat, url: url)
            }
            guard let self else { return }
            switch result {
            case .ok(let message):
                if self.local.chat == chat { self.local = self.local.sent(send.id, message) }
            case .failed(let error):
                self.local = self.local.sendFailed(send.id, error.sendFailure)
            }
        }
    }

    // MARK: Changing own messages

    private func editWindow() -> Int64? {
        editWindowMs() ?? local.limits?.editWindowMs
    }

    /// The actions of a message, asked for by holding it or with its "more" button.
    func openActions(_ message: ChatMessage) {
        guard message.hasActions else { return }
        local.actions = MessageActions(messageId: message.id, edit: editAction(message, nowMs: now(), windowMs: editWindow()))
        if message.canReact { loadPicks() }
    }

    // MARK: Reactions (FR-5.122, FR-5.123)

    /// The chips are read out by the names of their emoji, in the app's language. Names that
    /// are not known yet are looked up off the main thread.
    private func nameChipEmoji() {
        let language = emojiLanguage()
        let known = local.emoji.language == language ? local.emoji.names : [:]
        let missing = Set(local.messages.flatMap { $0.reactions.map(\.emoji) }).subtracting(known.keys)
        guard !missing.isEmpty else { return }
        let data = emojiData
        Task { [weak self] in
            let names = await Task.detached {
                Dictionary(uniqueKeysWithValues: missing.map { ($0, data.name($0, language: language)) })
            }.value
            guard let self else { return }
            self.local.emoji = self.local.emoji.forLanguage(language)
            self.local.emoji.names.merge(names) { _, new in new }
        }
    }

    /// The quick row and "Recently used", and the names of the skin tones.
    private func loadPicks() {
        let language = emojiLanguage()
        let data = emojiData
        Task { [weak self, chats] in
            guard let picks = await chats.emojiPicks(language: language) else { return }
            let toneNames = await Task.detached { data.toneNames(language: language) }.value
            guard let self else { return }
            var emoji = self.local.emoji.forLanguage(language)
            emoji.quick = picks.quick
            emoji.recent = picks.recent
            emoji.toneNames = toneNames
            self.local.emoji = emoji
        }
    }

    /// Adds the user's reaction `emoji` (with its skin tone) to the message `messageId`, or takes
    /// it back when it is there. Over a limit it says why instead (FR-27.43, FR-27.44).
    func react(_ messageId: String, emoji: String) {
        guard let message = local.messages.first(where: { $0.id == messageId }), message.canReact else { return }
        let add = !message.reactedWith(emoji)
        if add, let block = reactionBlock(message.reactions, emoji: emoji) {
            local.notice = block == .messageFull ? .reactionMessageFull : .reactionPersonFull
            return
        }
        local.actions = nil
        local.picker = nil
        Task { [weak self, chats] in
            let result = await chats.react(messageId: messageId, emoji: emoji, add: add)
            guard let self else { return }
            switch result {
            case .ok(let reactions):
                self.local = self.local.reactionsChanged(messageId, reactions)
                self.local.announcement = add ? .reactionAdded : .reactionRemoved
                self.nameChipEmoji()
            case .failed:
                self.local.notice = .reactionFailed
            }
        }
    }

    /// "More reactions" in the quick row or the "+" chip: the emoji picker for `messageId`.
    func openPicker(_ messageId: String) {
        guard let message = local.messages.first(where: { $0.id == messageId }), message.canReact else { return }
        emojiSearchTask?.cancel()
        local.actions = nil
        local.picker = EmojiPickerLocal(messageId: messageId)
        loadPicks()
        let language = emojiLanguage()
        if local.emoji.catalog != nil, local.emoji.language == language { return }
        let data = emojiData
        Task { [weak self] in
            let catalog = await Task.detached { data.catalog(language: language) }.value
            guard let self else { return }
            self.local.emoji = self.local.emoji.forLanguage(language)
            self.local.emoji.catalog = catalog
        }
    }

    /// The search field of the picker; an empty search shows the categories again.
    func searchEmoji(_ query: String) {
        guard var picker = local.picker else { return }
        emojiSearchTask?.cancel()
        picker.query = query
        picker.results = nil
        local.picker = picker
        if query.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let language = emojiLanguage()
        emojiSearchTask = Task { [weak self, chats] in
            let results = await chats.searchEmoji(query, language: language)
            guard let self, !Task.isCancelled, self.local.picker?.query == query else { return }
            self.local.picker?.results = results
        }
    }

    /// The skin tone of every emoji, 0 (none) to 5; saved for the whole app.
    func setSkinTone(_ tone: Int) {
        Task { [weak self, chats] in
            if case .failed = await chats.setSkinTone(tone) { self?.local.notice = .reactionFailed }
        }
    }

    /// "View reactions", or holding a chip: who reacted with which emoji.
    func openReactions(_ messageId: String) {
        guard local.messages.contains(where: { $0.id == messageId && !$0.reactions.isEmpty }) else { return }
        local.actions = nil
        local.reactionsOf = messageId
    }

    /// "+N" and "Show fewer" under a message with more than ten chips.
    func toggleChips(_ messageId: String) {
        if local.expandedChips.contains(messageId) {
            local.expandedChips.remove(messageId)
        } else {
            local.expandedChips.insert(messageId)
        }
    }

    /// "Report" is offered for messages of others (FR-5.142).
    func canReport(_ message: ChatMessage) -> Bool {
        reports?.canReport(message) ?? false
    }

    /// "Report": the actions close and the report sheet opens.
    func report(_ message: ChatMessage) {
        local.actions = nil
        reports?.openMessage(message)
    }

    /// "Edit": the text of the message goes into the message field.
    func startEdit(_ messageId: String) {
        // The time for editing may have run out while the actions were open.
        if let message = local.messages.first(where: { $0.id == messageId }),
           editAction(message, nowMs: now(), windowMs: editWindow()) == .offered {
            mentionTask?.cancel()
            local = local.editing(message)
        } else {
            local.actions = nil
        }
    }

    func cancelEdit() {
        if local.edit?.saving == true { return }
        local = local.editEnded()
    }

    /// "Save": the message gets the text of the field. Text that was not changed ends editing
    /// without a word. No text at all would leave nothing of the message, which is a deletion
    /// and asks first; a message with a picture keeps the picture and loses its caption.
    private func save() {
        guard let chat = local.chat, let waiting = local.edit else { return }
        if waiting.saving || !canSave(local.draft, limits: local.limits) { return }
        let text = local.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == waiting.original {
            local = local.editEnded()
            return
        }
        mentionTask?.cancel()
        local.edit?.saving = true
        local.mentions = []
        Task { [weak self, chats] in
            let result = await chats.edit(chat, messageId: waiting.messageId, text: text)
            guard let self else { return }
            // Not when the message was deleted elsewhere meanwhile: editing ended with that.
            let editing = self.local.edit?.messageId == waiting.messageId
            switch result {
            case .ok(let message):
                var next = self.local.changed(message)
                if editing { next = next.editEnded() }
                next.announcement = message.editAnnouncement
                self.local = next
            case .failed(let error):
                guard editing else { return }
                self.local.edit = waiting
                if text.isEmpty, error == .invalidInput {
                    self.local.deleteAsk = waiting.messageId
                } else {
                    // The text stays in the field: nothing the user typed is lost.
                    self.local.notice = .changeFailed
                }
            }
        }
    }

    /// "Delete": asks first, every time.
    func askDelete(_ messageId: String) {
        local.actions = nil
        local.deleteAsk = messageId
    }

    /// The answer was no. An edit that led to the question goes on.
    func cancelDelete() {
        if local.deleting { return }
        local.deleteAsk = nil
    }

    func confirmDelete() {
        guard let chat = local.chat, let messageId = local.deleteAsk, !local.deleting else { return }
        local.deleting = true
        Task { [weak self, chats] in
            let result = await chats.delete(chat, messageId: messageId)
            guard let self else { return }
            var next = self.local
            next.deleting = false
            next.deleteAsk = nil
            switch result {
            case .ok(let message):
                next = next.changed(message)
                next.announcement = message.pendingChange == nil ? .deleted : .notDeletedYet
            case .failed:
                next.notice = .deleteFailed
            }
            self.local = next
        }
    }

    /// "Try again" on a change that was not sent.
    func retryChange(_ messageId: String) {
        change { chats, chat in await chats.retryChange(chat, messageId: messageId) }
    }

    /// "Discard edit" and "Dismiss": the message shows what other people see.
    func discardChange(_ messageId: String) {
        change { chats, chat in await chats.discardChange(chat, messageId: messageId) }
    }

    private func change(_ command: @escaping @Sendable (ChatStore, ChatId) async -> Outcome<ChatMessage>) {
        guard let chat = local.chat else { return }
        Task { [weak self, chats] in
            let result = await command(chats, chat)
            guard let self else { return }
            switch result {
            case .ok(let message): self.local = self.local.changed(message)
            case .failed: self.local.notice = .changeFailed
            }
        }
    }

    /// The screen reader was given the words.
    func announced() {
        local.announcement = nil
    }

    // MARK: Sheets, links, pictures

    func openImageSources() {
        local.sheet = .imageSource
        local.filesUnavailable = nil
        guard let chat = local.chat, chat.isChannel else { return }
        Task { [weak self, chats] in
            let unavailable = await chats.fileSharingUnavailable()
            guard let self, self.local.chat == chat else { return }
            self.local.filesUnavailable = unavailable
        }
    }

    // MARK: Files

    /// Files the user chose in a picker: each is copied into the app and becomes a chip of the
    /// message field. More than `maxAttachedFiles` are refused; one over 2 GB is refused at once.
    func filesPicked(_ files: [PickedFile]) {
        guard !files.isEmpty, let chat = local.chat, chat.isChannel else { return }
        let firstKey = nextFileKey
        nextFileKey += Int64(files.count)
        var current = local
        current.sheet = nil
        let (next, toCopy, tooMany) = current.filesPicked(files, firstKey: firstKey)
        local = next
        if tooMany { local.notice = .tooManyFiles }
        for (key, file) in toCopy {
            Task { [weak self] in await self?.attach(key, file) }
        }
    }

    private func attach(_ key: Int64, _ file: PickedFile) async {
        var chip: FileChip?
        if let target = await chats.fileCopyTarget(file.name), await copier(file.source, target) {
            chip = await chats.addFileChip(target).value
        }
        guard local.attached.contains(where: { $0.key == key }) else {
            // The user took it out while it was copied: its copy goes with the chip.
            if let chip { await chats.removeFileChip(chip.id) }
            return
        }
        local = local.fileAttached(key, chip: chip)
    }

    /// Takes a chosen file out of the message field; the app's copy of it is deleted.
    func removeAttached(_ key: Int64) {
        guard let file = local.attached.first(where: { $0.key == key }) else { return }
        local.attached.removeAll { $0.key == key }
        dropChips([file])
    }

    private func dropChips(_ files: [AttachedFile]) {
        let ids = files.compactMap(\.chipId)
        if ids.isEmpty { return }
        Task { [chats] in
            for id in ids { await chats.removeFileChip(id) }
        }
    }

    private func sendFiles(_ chat: ChatId, chipIds: [UInt64]) {
        Task { [weak self, chats] in
            let result = await chats.sendFiles(chat, chipIds: chipIds)
            guard let self else { return }
            switch result {
            case .ok(let posted):
                guard self.local.chat == chat else { return }
                var next = self.local
                next.messages = merge(next.messages, posted)
                // A chip that was posted leaves the field even if its event comes later.
                next.attached.removeAll { file in file.chipId.map(chipIds.contains) == true }
                next.scrollToken += 1
                self.local = next
            case .failed:
                self.local.notice = .filesNotSent
            }
        }
    }

    /// "Download" on a card: first the confirmation with name, size, sender and checksum.
    func askDownload(_ shareId: String) {
        if local.messages.card(shareId)?.canDownload == true { local.downloadAsk = shareId }
    }

    func cancelDownloadAsk() {
        local.downloadAsk = nil
    }

    /// The user confirmed the download; nothing of the file was loaded before this.
    func confirmDownload() {
        guard let shareId = local.downloadAsk else { return }
        local.downloadAsk = nil
        finishing.removeValue(forKey: shareId)?.end()
        finishing[shareId] = backgroundFinish()
        Task { [weak self, chats] in
            guard case .failed = await chats.downloadFile(shareId), let self else { return }
            self.finishing.removeValue(forKey: shareId)?.end()
            self.local.notice = .downloadNotStarted
        }
    }

    /// "Cancel" of a waiting or running download.
    func cancelDownload(_ shareId: String) {
        Task { [chats] in await chats.cancelDownload(shareId) }
    }

    /// "Stop sharing" on an own card: nobody can download the file any more.
    func stopSharing(_ shareId: String) {
        Task { [chats] in await chats.stopSharing(shareId) }
    }

    /// "Open" or "Save" on a downloaded and checked file. A program or script is opened only
    /// after the warning once more (`confirmOpen`).
    func handOver(_ card: FileCard, _ kind: FileRequestKind) {
        if kind == .open && card.risky {
            local.openAsk = card.shareId
            return
        }
        request(card, kind)
    }

    /// "Open anyway" after the warning.
    func confirmOpen() {
        guard let card = local.openAsk.flatMap({ local.messages.card($0) }) else { return }
        local.openAsk = nil
        request(card, .open)
    }

    private func request(_ card: FileCard, _ kind: FileRequestKind) {
        Task { [weak self, chats] in
            let path = await chats.downloadedFile(card.shareId)
            guard let self else { return }
            if let path, FileManager.default.fileExists(atPath: path) {
                self.local.fileRequest = FileRequest(kind: kind, path: path, name: card.name)
            } else {
                self.local.notice = .fileGone
            }
        }
    }

    /// The file went to the system; `notice` says how it ended, when there is something to say.
    func fileRequestDone(_ notice: ChatNotice? = nil) {
        local.fileRequest = nil
        if let notice { local.notice = notice }
    }

    func openGifs() {
        local.sheet = .gifs
        refreshGifs()
    }

    private func refreshGifs() {
        Task { [weak self, chats] in
            let favourites = await chats.gifFavourites()
            self?.local.gifs = favourites
        }
    }

    func removeGif(_ url: String) {
        local.gifs.removeAll { $0.url == url }
        Task { [weak self, chats] in
            await chats.removeGifFavourite(url)
            self?.refreshGifs()
        }
    }

    /// Keeps a GIF of the chat as a favourite and says whether that worked.
    func addGif(_ url: String) {
        Task { [weak self, chats] in
            let added = await chats.addGifFavourite(url)
            if case .ok = added {
                self?.local.notice = .gifSaved
            } else {
                self?.local.notice = .gifNotSaved
            }
        }
    }

    func dismissNotice() {
        local.notice = nil
    }

    /// A link was tapped. It goes to the system browser; one whose text names another address
    /// first shows where it really leads.
    /// "×" on a preview card: it goes at once, and the engine remembers it with the message.
    func dismissPreview(_ message: ChatMessage, url: String) {
        var hidden = message
        hidden.dismissedPreviews.append(url)
        local = local.changed(hidden)
        Task { [chats] in await chats.dismissPreview(messageId: message.id, url: url) }
    }

    func tapLink(_ link: SafeLink) {
        if link.misleading {
            local.linkWarning = link
        } else {
            local.urlToOpen = link.url
        }
    }

    /// The user read the warning and wants to open the link anyway.
    func confirmLink() {
        local.urlToOpen = local.linkWarning?.url
        local.linkWarning = nil
    }

    /// The address was handed to the system.
    func urlOpened() {
        local.urlToOpen = nil
    }

    func openViewer(_ source: ChatImageSource) {
        local.viewer = source
    }

    func closeViewer() {
        local.viewer = nil
    }

    /// Closes whichever sheet is open.
    func dismissSheet() {
        local.sheet = nil
        local.linkWarning = nil
        local.actions = nil
        local.picker = nil
        local.reactionsOf = nil
        emojiSearchTask?.cancel()
        local.downloadAsk = nil
        local.openAsk = nil
        if !local.deleting { local.deleteAsk = nil }
    }
}

private extension ChatMessage {
    var editAnnouncement: ChatAnnouncement? {
        if pendingChange != nil { return .editNotSent }
        // Text that says the same as before changed nothing.
        return editedAtMs == nil ? nil : .edited
    }
}

private extension ConnectionError {
    var sendFailure: SendFailure {
        switch self {
        case .invalidInput, .permissionDenied: .refused
        default: .notSent
        }
    }
}
