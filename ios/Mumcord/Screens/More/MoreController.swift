// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import Observation

/// What the user does on the More tab and on the server list's More screen: the profile, the
/// themes, the activity log and the settings. Every setting is saved at once; a failure is shown
/// like a refusal. The start and the end of a connection start it afresh.
///
/// An object of its own, apart from `AppModel`, like the Messages tab: only the More tab's own
/// views read it.
@MainActor
@Observable
final class MoreController {
    private(set) var local = MoreLocal()
    /// Notifications name the sender and leave the message out.
    private(set) var senderOnly: Bool
    /// The user's own profile and its editor (FR-5.80).
    let profile: ProfileController
    /// The themes screen (FR-5.81).
    let themes: ThemesController
    /// Noise suppression level, bitrate, Music quality and low-latency mode (Settings → Voice),
    /// also the voice view's panel and the channels' audio profiles.
    let voiceQuality: VoiceQualityController

    /// Switches the talk mode as the voice view does, where a held talk button is let go. Set
    /// by the model that owns the voice view.
    @ObservationIgnored var switchTalkMode: (TalkMode) -> Void = { _ in }
    /// Opens the app's page in the system settings, where iOS offers its language. Set by the
    /// app; nothing in the tests of this class.
    @ObservationIgnored var openLanguageSettings: () -> Void = {}

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let messageSettings: MessageNotificationSettings
    @ObservationIgnored private let languages: AppLanguages
    @ObservationIgnored private let emojiData: EmojiData
    /// The last change of a setting; the next one waits for it, so that a switch flipped twice
    /// quickly ends as it was left. (The store keeps two changes from saving over each other,
    /// but not in the order they were made.)
    @ObservationIgnored private var save: Task<Void, Never>?

    init(
        store: SessionStore,
        messageSettings: MessageNotificationSettings,
        languages: AppLanguages = .phoneOnly,
        emojiData: EmojiData = BridgeEmojiData()
    ) {
        self.store = store
        self.emojiData = emojiData
        self.messageSettings = messageSettings
        self.languages = languages
        senderOnly = messageSettings.senderOnly
        profile = ProfileController(store: store)
        themes = ThemesController(store: store)
        voiceQuality = VoiceQualityController(store: store)
        let states = store.states()
        Task { [weak self] in
            // Only the start and the end of a connection start the screens afresh: the server
            // list's More screen changes settings without one, and each change is a new state.
            var shown = false
            for await state in states {
                guard let self else { return }
                guard state.showsServer != shown else { continue }
                shown = state.showsServer
                if self.local != MoreLocal() { self.local = MoreLocal() }
                self.themes.reset()
            }
        }
        profile.onClosed = { [weak self] in self?.back() }
        // The system settings can change the app's language; iOS then starts the app afresh, so
        // the shared setting follows it once the saved settings are read at the start.
        let settingsStates = store.states()
        Task { [weak self] in
            for await state in settingsStates {
                guard let settings = state.appSettings else { continue }
                self?.syncLanguage(saved: settings.language)
                return
            }
        }
        // The setting is read from the engine, which can take longer than drawing the switch.
        let senderOnlyStates = messageSettings.senderOnlyStates()
        Task { [weak self] in
            for await senderOnly in senderOnlyStates {
                self?.senderOnly = senderOnly
            }
        }
    }

    /// The More tab as a value; with `fromServerList` and no server shown, the server list's
    /// More screen. Nil while neither is shown.
    func uiState(
        session: SessionState,
        serverName: String,
        output: OutputState,
        fromServerList: Bool = false,
        voiceQuality: VoiceQualityUi? = nil
    ) -> MoreUiState? {
        moreUiState(
            session: session,
            local: local,
            serverName: serverName,
            output: output,
            senderOnly: senderOnly,
            extras: MoreExtras(profile: profile.own, profileEdit: profile.edit, themes: themes.local),
            fromServerList: fromServerList,
            voiceQuality: voiceQuality
        )
    }

    // MARK: Profile and themes

    func openProfile() {
        profile.open()
        local.page = .editProfile
    }

    func openThemes() {
        local.page = .themes
    }

    func openAbout() {
        local.page = .about
    }

    /// The licences; the caller has them read (`AppModel.openLicences`).
    func openLicences() {
        local.page = .licences
    }

    /// The crash reports; the caller has them read (`AppModel.openCrashReports`).
    func openCrashReports() {
        local.page = .crashReports
    }

    // MARK: Activity

    func openActivity() {
        local.page = .activity
        local.seenActivityId = newestActivity
    }

    func selectFilter(_ filter: ActivityFilter) {
        local.filter = filter
    }

    /// Back to the list of the More tab, or to About from the screens it leads to; what was in
    /// the log until now counts as seen.
    func back() {
        switch local.page {
        case .themes: themes.reset()
        case .editProfile: profile.discard()
        case .licences, .crashReports:
            local.page = .about
            return
        case .ownWords:
            local.page = .settings
            local.wordDraft = ""
            local.wordRefused = false
            return
        case .main, .activity, .settings, .about: break
        }
        if local.page == .activity { local.seenActivityId = newestActivity }
        local.page = .main
        local.sheet = nil
    }

    private var newestActivity: UInt64? {
        store.state.activity.first?.id
    }

    // MARK: Settings

    /// Opens the settings; the voice settings are read by `VoiceQualityController` while shown.
    func openSettings() {
        local.page = .settings
        local.previewCacheCleared = nil
    }

    func openSheet(_ sheet: SettingsSheet) {
        local.sheet = sheet
        if sheet == .skinTone { readToneNames() }
    }

    /// The tone names come from the emoji data, which is read off the main thread.
    private func readToneNames() {
        let data = emojiData
        let language = currentEmojiLanguage()
        Task { [weak self] in
            let names = await Task.detached { data.toneNames(language: language) }.value
            self?.local.toneNames = names
        }
    }

    func selectSkinTone(_ tone: Int) {
        closeSheet()
        changeApp { $0.emojiSkinTone = UInt8(tone) }
    }

    func closeSheet() {
        local.sheet = nil
    }

    func changeMobile(_ change: @escaping @Sendable (inout MobileSettings) -> Void) {
        saveNext { store in await store.updateMobileSettings(change) }
    }

    func changeApp(_ change: @escaping @Sendable (inout AppSettings) -> Void) {
        saveNext { store in await store.updateAppSettings(change) }
    }

    // MARK: Content filter

    /// "Hide offensive words" (FR-5.151): masks listed words in chats, names and comments.
    func setHideOffensiveWords(_ on: Bool) {
        changeContentFilter { $0.enabled = on }
    }

    /// The own words of the content filter (FR-5.152), from the settings.
    func openOwnWords() {
        local.page = .ownWords
        local.wordDraft = ""
        local.wordRefused = false
        local.importWords = nil
    }

    func changeWordDraft(_ text: String) {
        local.wordDraft = text
        local.wordRefused = false
    }

    /// Adds the typed word; the bridge refuses one that is too long or has no letter in it.
    func addOwnWord() {
        let word = local.wordDraft.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return }
        let previous = save
        save = Task { [weak self, store] in
            await previous?.value
            var filter = store.state.contentFilter ?? contentFilterOff
            filter.ownWords.append(word)
            switch await store.setContentFilter(filter) {
            case .ok:
                if self?.local.wordDraft.trimmingCharacters(in: .whitespaces) == word { self?.local.wordDraft = "" }
            case .failed(.invalidInput):
                self?.local.wordRefused = true
            case .failed:
                store.reportFailure()
            }
        }
    }

    func removeOwnWord(_ word: String) {
        changeContentFilter { $0.ownWords.removeAll { $0 == word } }
    }

    /// "Import standard list": asks the bridge which words of the built-in lists in use are not
    /// among the own words yet, then asks to confirm with their number. Needs no network.
    func requestImportStandardWords() {
        Task { [weak self, store] in
            switch await store.contentFilterStandardWords() {
            case .ok(let words):
                if self?.local.page == .ownWords { self?.local.importWords = words }
            case .failed:
                store.reportFailure()
            }
        }
    }

    /// Adds the confirmed words of the standard list to the own words.
    func confirmImportStandardWords() {
        guard let words = local.importWords else { return }
        local.importWords = nil
        guard !words.isEmpty else { return }
        changeContentFilter { $0.ownWords.append(contentsOf: words) }
    }

    func cancelImportStandardWords() {
        local.importWords = nil
    }

    private func changeContentFilter(_ change: @escaping @Sendable (inout ContentFilterSettings) -> Void) {
        saveNext { store in
            var filter = store.state.contentFilter ?? contentFilterOff
            change(&filter)
            switch await store.setContentFilter(filter) {
            case .ok: return .ok(())
            case .failed(let error): return .failed(error)
            }
        }
    }

    private func saveNext(_ command: @escaping @Sendable (SessionStore) async -> Outcome<Void>) {
        let previous = save
        save = Task { [store] in
            await previous?.value
            if case .failed = await command(store) { store.reportFailure() }
        }
    }

    /// A level from the noise suppression sheet: closes it and saves the level.
    func selectNoiseSuppression(_ level: NoiseSuppression) {
        closeSheet()
        voiceQuality.setNoiseSuppression(level)
    }

    func setSenderOnly(_ senderOnly: Bool) {
        messageSettings.setSenderOnly(senderOnly)
    }

    /// The same switch as in the voice view.
    func selectTalkMode(_ mode: TalkMode) {
        closeSheet()
        switchTalkMode(mode)
    }

    func selectDefaultOutput(_ output: DefaultOutput) {
        closeSheet()
        changeMobile { $0.defaultOutput = output }
    }

    func selectPreviewCacheDays(_ days: UInt32?) {
        closeSheet()
        changeApp { $0.previewCacheDays = days }
    }

    /// "Clear now": deletes the cached link previews and says how much that freed.
    func clearPreviewCache() {
        Task {
            switch await store.call("clear preview cache", { try await $0.clearLinkPreviewCache() }) {
            case .ok(let bytes): local.previewCacheCleared = bytes
            case .failed: store.reportFailure()
            }
        }
    }

    func selectHistoryAge(_ days: UInt32?) {
        closeSheet()
        changeApp { $0.historyMaxAgeDays = days }
    }

    // MARK: Language

    /// Saves the system's language for the app as the shared setting where they differ.
    func syncLanguage(saved: String?) {
        let system = languages.current()
        if saved != system { changeApp { $0.language = system } }
    }
}
