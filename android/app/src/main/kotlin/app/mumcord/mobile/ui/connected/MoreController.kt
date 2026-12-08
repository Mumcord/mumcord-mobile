// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.AppSettings
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.DefaultOutput
import app.mumcord.mobile.bridge.DirectConnections
import app.mumcord.mobile.bridge.MobileSettings
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.TalkMode
import app.mumcord.mobile.session.AppLanguages
import app.mumcord.mobile.session.ConnectionError
import app.mumcord.mobile.session.EmojiData
import app.mumcord.mobile.session.currentEmojiLanguage
import app.mumcord.mobile.session.MessageNotificationSettings
import app.mumcord.mobile.session.Outcome
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.crash.CrashSource
import app.mumcord.mobile.ui.about.AboutController
import app.mumcord.mobile.ui.crash.CrashController
import app.mumcord.mobile.ui.profile.ProfileController
import app.mumcord.mobile.ui.themes.ThemesController
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * What the user does on the More tab: the activity log and the settings. Every setting is
 * saved at once; a failure is shown like a refusal. The end of a connection starts it afresh.
 */
class MoreController(
    private val repository: SessionRepository,
    private val connected: ConnectedController,
    private val messageSettings: MessageNotificationSettings,
    private val scope: CoroutineScope,
    /** About Mumcord, its licences and the update notice (FR-5.100, FR-5.101). */
    val about: AboutController,
    /** The saved crash reports under About (FR-5.103); the app shares them with the server list's notice. */
    val crashes: CrashController = CrashController(CrashSource.None, scope),
    private val languages: AppLanguages = AppLanguages.PhoneOnly,
    /** The names of the skin tones, read off the main thread on [emojiDispatcher]. */
    private val emojiData: EmojiData = EmojiData.Bridge,
    private val emojiDispatcher: CoroutineDispatcher = Dispatchers.Default,
    /** Noise suppression and the voice quality of Settings → Voice. */
    val voiceQuality: VoiceQualityController = VoiceQualityController(repository, scope),
) {
    /** Whether the settings offer a language; on Android 12 the app follows the phone's. */
    val languageChoice: Boolean = languages.available

    private val mutableLocal = MutableStateFlow(MoreLocal())
    val local: StateFlow<MoreLocal> = mutableLocal.asStateFlow()

    /** The user's own profile and its editor (FR-5.80). */
    val profile = ProfileController(repository, scope, onClosed = ::back)

    /** The themes screen (FR-5.81). */
    val themes = ThemesController(repository, scope)

    /** The profile and themes state the More tab shows besides [local]. */
    val extras: Flow<MoreExtras> = combine(profile.own, profile.edit, themes.local, about.local, crashes.local, ::MoreExtras)

    init {
        scope.launch {
            repository.state.map { it.showsServer }.distinctUntilChanged().collect { shown ->
                if (!shown) {
                    mutableLocal.value = MoreLocal()
                    themes.reset()
                }
            }
        }
    }

    fun openProfile() {
        profile.open()
        mutableLocal.update { it.copy(page = MorePage.EditProfile) }
    }

    fun openThemes() = mutableLocal.update { it.copy(page = MorePage.Themes) }

    fun openActivity() = mutableLocal.update { it.copy(page = MorePage.Activity, seenActivityId = newestActivity()) }

    fun openAbout() = mutableLocal.update { it.copy(page = MorePage.About) }

    fun openLicences() {
        about.loadLicences()
        mutableLocal.update { it.copy(page = MorePage.Licences) }
    }

    fun openCrashReports() {
        crashes.loadReports()
        mutableLocal.update { it.copy(page = MorePage.CrashReports) }
    }

    fun selectFilter(filter: ActivityFilter) = mutableLocal.update { it.copy(filter = filter) }

    /** Opens the settings; the voice settings are read while they are open. */
    fun openSettings() {
        mutableLocal.update { it.copy(page = MorePage.Settings, previewCacheCleared = null) }
    }

    /**
     * Back to the list of the More tab, or from the licences and the crash reports to About; what
     * was in the log until now counts as seen.
     */
    fun back() {
        val page = mutableLocal.value.page
        if (page == MorePage.Licences || page == MorePage.CrashReports) return mutableLocal.update { it.copy(page = MorePage.About) }
        if (page == MorePage.OwnWords) return mutableLocal.update { it.copy(page = MorePage.Settings, wordDraft = "", wordRefused = false) }
        when (mutableLocal.value.page) {
            MorePage.Themes -> themes.reset()
            MorePage.EditProfile -> profile.discard()
            else -> Unit
        }
        mutableLocal.update {
            val seen = if (it.page == MorePage.Activity) newestActivity() else it.seenActivityId
            it.copy(page = MorePage.Main, seenActivityId = seen, sheet = null)
        }
    }

    fun openSheet(sheet: SettingsSheet) {
        mutableLocal.update { it.copy(sheet = sheet) }
        if (sheet != SettingsSheet.SkinTone) return
        scope.launch {
            val names = withContext(emojiDispatcher) { emojiData.toneNames(currentEmojiLanguage()) }
            mutableLocal.update { it.copy(toneNames = names) }
        }
    }

    /** The skin tone of emoji in reactions and the picker, 0 (none) to 5 (FR-5.123). */
    fun selectSkinTone(tone: Int) {
        closeSheet()
        changeApp { it.copy(emojiSkinTone = tone.toUByte()) }
    }

    fun closeSheet() = mutableLocal.update { it.copy(sheet = null) }

    fun changeMobile(change: (MobileSettings) -> MobileSettings) {
        scope.launch { report(repository.updateMobileSettings(change)) }
    }

    fun changeApp(change: (AppSettings) -> AppSettings) {
        scope.launch { report(repository.updateAppSettings(change)) }
    }

    /** Either position of the switch is a decision, so the engine no longer asks. */
    fun setDirectConnections(allowed: Boolean) {
        changeApp { it.copy(directConnections = if (allowed) DirectConnections.ALLOWED else DirectConnections.REFUSED) }
    }

    fun selectNoiseSuppression(level: NoiseSuppression) {
        closeSheet()
        voiceQuality.setNoiseSuppression(level)
    }

    fun setSenderOnly(senderOnly: Boolean) = messageSettings.setSenderOnly(senderOnly)

    /** The same switch as in the voice view; a held talk button is let go. */
    fun selectTalkMode(mode: TalkMode) {
        closeSheet()
        connected.selectTalkMode(mode)
    }

    fun selectDefaultOutput(output: DefaultOutput) {
        closeSheet()
        changeMobile { it.copy(defaultOutput = output) }
    }

    fun selectHistoryAge(days: UInt?) {
        closeSheet()
        changeApp { it.copy(historyMaxAgeDays = days) }
    }

    fun selectPreviewCacheDays(days: UInt?) {
        closeSheet()
        changeApp { it.copy(previewCacheDays = days) }
    }

    /** "Clear now": deletes the cached link previews and says how much that freed. */
    fun clearPreviewCache() {
        scope.launch {
            when (val result = repository.chat.clearPreviewCache()) {
                is Outcome.Ok -> mutableLocal.update { it.copy(previewCacheCleared = result.value) }
                is Outcome.Failed -> repository.reportFailure()
            }
        }
    }

    /** "Hide offensive words" (FR-5.151): masks listed words in chats, names and comments. */
    fun setHideOffensiveWords(on: Boolean) = changeContentFilter { it.copy(enabled = on) }

    /** The own words of the content filter (FR-5.152), from the settings. */
    fun openOwnWords() = mutableLocal.update { it.copy(page = MorePage.OwnWords, wordDraft = "", wordRefused = false, importWords = null) }

    fun changeWordDraft(text: String) = mutableLocal.update { it.copy(wordDraft = text, wordRefused = false) }

    /** Adds the typed word; the bridge refuses one that is too long or has no letter in it. */
    fun addOwnWord() {
        val word = mutableLocal.value.wordDraft.trim()
        if (word.isEmpty()) return
        scope.launch {
            val filter = repository.state.value.contentFilter ?: CONTENT_FILTER_OFF
            when (val saved = repository.setContentFilter(filter.copy(ownWords = filter.ownWords + word))) {
                is Outcome.Ok -> mutableLocal.update { if (it.wordDraft.trim() == word) it.copy(wordDraft = "") else it }
                is Outcome.Failed ->
                    if (saved.error == ConnectionError.InvalidInput) {
                        mutableLocal.update { it.copy(wordRefused = true) }
                    } else {
                        repository.reportFailure()
                    }
            }
        }
    }

    fun removeOwnWord(word: String) = changeContentFilter { filter -> filter.copy(ownWords = filter.ownWords - word) }

    /**
     * "Import standard list": asks the bridge which words of the built-in lists in use are not
     * among the own words yet, then asks to confirm with their number. Needs no network.
     */
    fun requestImportStandardWords() {
        scope.launch {
            when (val words = repository.contentFilterStandardWords()) {
                is Outcome.Ok -> mutableLocal.update { if (it.page == MorePage.OwnWords) it.copy(importWords = words.value) else it }
                is Outcome.Failed -> repository.reportFailure()
            }
        }
    }

    /** Adds the confirmed words of the standard list to the own words. */
    fun confirmImportStandardWords() {
        val words = mutableLocal.value.importWords ?: return
        mutableLocal.update { it.copy(importWords = null) }
        if (words.isNotEmpty()) changeContentFilter { filter -> filter.copy(ownWords = filter.ownWords + words) }
    }

    fun cancelImportStandardWords() = mutableLocal.update { it.copy(importWords = null) }

    private fun changeContentFilter(change: (ContentFilterSettings) -> ContentFilterSettings) {
        scope.launch {
            val filter = repository.state.value.contentFilter ?: CONTENT_FILTER_OFF
            if (repository.setContentFilter(change(filter)) is Outcome.Failed) repository.reportFailure()
        }
    }

    /** Shows the app in [language], null following the phone, and saves it as the shared setting. */
    fun selectLanguage(language: String?) {
        closeSheet()
        // The system recreates the screens in the new language while the setting is saved.
        languages.set(language)
        changeApp { it.copy(language = language) }
    }

    /**
     * The phone's settings can change the app's language too (Android 13 and later), so the
     * shared setting follows the phone's per-app language. Called whenever the screens are
     * created, which a language change does.
     */
    fun syncLanguage() {
        // The content filter adds the built-in word list of the language the screens show.
        scope.launch { repository.setContentFilterLanguage(currentEmojiLanguage()) }
        if (!languages.available) return
        scope.launch {
            val saved = repository.state.mapNotNull { it.appSettings }.first().language
            val system = languages.current()
            if (saved != system) report(repository.updateAppSettings { it.copy(language = system) })
        }
    }

    private fun newestActivity(): ULong? = repository.state.value.activity.firstOrNull()?.id

    private fun report(outcome: Outcome<Unit>) {
        if (outcome is Outcome.Failed) repository.reportFailure()
    }
}
