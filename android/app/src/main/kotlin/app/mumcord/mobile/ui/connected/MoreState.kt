// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.ActivityEntry
import app.mumcord.mobile.bridge.AppSettings
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.DirectConnections
import app.mumcord.mobile.bridge.MobileSettings
import app.mumcord.mobile.bridge.TalkMode
import app.mumcord.mobile.platform.call.OutputKind
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.ui.about.AboutLocal
import app.mumcord.mobile.ui.about.AboutUiState
import app.mumcord.mobile.ui.about.Licences
import app.mumcord.mobile.ui.about.aboutUiState
import app.mumcord.mobile.ui.crash.CrashLocal
import app.mumcord.mobile.ui.profile.OwnProfile
import app.mumcord.mobile.ui.profile.ProfileEdit
import app.mumcord.mobile.ui.profile.ProfileEditUiState
import app.mumcord.mobile.ui.profile.profileEditUiState
import app.mumcord.mobile.ui.themes.ThemesLocal
import app.mumcord.mobile.ui.themes.ThemesUiState
import app.mumcord.mobile.ui.themes.appThemeName
import app.mumcord.mobile.ui.themes.themesUiState

/** What the More tab shows: its list, or one of the screens it leads to. */
enum class MorePage { Main, Activity, Settings, OwnWords, EditProfile, Themes, About, Licences, CrashReports }

/** The choices of the settings that open a sheet. */
enum class SettingsSheet { TalkMode, NoiseSuppression, DefaultOutput, HistoryAge, PreviewCache, Language, SkinTone }

/** The content filter after a fresh install: off, no own words. */
val CONTENT_FILTER_OFF = ContentFilterSettings(enabled = false, ownWords = emptyList())

/** The days after which chat history is deleted, as the desktop app offers them; null keeps it. */
val HISTORY_AGE_DAYS: List<UInt?> = listOf(null, 7u, 30u, 90u, 365u)

/** The days after which cached link previews are deleted, as the desktop app offers them; null keeps them. */
val PREVIEW_CACHE_DAYS: List<UInt?> = listOf(1u, 7u, 30u, null)

data class MoreLocal(
    val page: MorePage = MorePage.Main,
    val filter: ActivityFilter = ActivityFilter.All,
    /** The newest activity entry when the log was last looked at; null before that. */
    val seenActivityId: ULong? = null,
    val sheet: SettingsSheet? = null,
    /** The bytes "Clear now" freed, said under it until the settings close. */
    val previewCacheCleared: ULong? = null,
    /** The names of skin tone 1 … 5, read when their choice first opens. */
    val toneNames: List<String> = emptyList(),
    /** The word typed on the own words page, not added yet. */
    val wordDraft: String = "",
    /** The bridge refused the typed word (too long, or no letter in it). */
    val wordRefused: Boolean = false,
    /** "Import standard list" asks to confirm: the words it would add; null while not asked. */
    val importWords: List<String>? = null,
)

/** "Own words" of the content filter (FR-5.152): the list and the word being typed. */
data class OwnWordsUiState(
    val words: List<String>,
    val draft: String,
    val refused: Boolean,
    /** How many words "Import standard list" would add, while it asks to confirm; else null. */
    val importCount: Int? = null,
) {
    /** Adding needs a word, and one that is not in the list yet. */
    val canAdd: Boolean get() = draft.isNotBlank() && words.none { it.equals(draft.trim(), ignoreCase = true) }
}

/** The settings screen (mockup `16-settings`). */
data class SettingsUiState(
    val mobile: MobileSettings,
    val app: AppSettings,
    val talkMode: TalkMode,
    /**
     * Noise suppression and the voice quality, read each time the settings open; null while
     * they are being read: the rows wait for them.
     */
    val voiceQuality: VoiceQualityUi?,
    /** "Earpiece" is only offered on a phone that has one. */
    val hasEarpiece: Boolean,
    /**
     * False on the server list's More screen: the microphone level only moves while the voice
     * runs, so its row is left out there.
     */
    val connected: Boolean,
    val senderOnly: Boolean,
    val sheet: SettingsSheet?,
    val previewCacheCleared: ULong? = null,
    /** Whether the language row is shown; on Android 12 the app follows the phone's language. */
    val languageChoice: Boolean = false,
    /** The names of skin tone 1 … 5 for their choice; empty until read. */
    val toneNames: List<String> = emptyList(),
    /** "Hide offensive words" and the own words; off until read. */
    val contentFilter: ContentFilterSettings = CONTENT_FILTER_OFF,
) {
    /**
     * The switch is on only after the user said yes, as on the desktop: while undecided it is off
     * and the engine asks the first time a direct connection would be used.
     */
    val directConnectionsAllowed: Boolean get() = app.directConnections == DirectConnections.ALLOWED
}

data class MoreUiState(
    val page: MorePage,
    /**
     * False for the server list's More screen, which shows only what works without a server:
     * no profile, activity, blocked people or Disconnect.
     */
    val connected: Boolean,
    val serverName: String,
    /** Entries by others since the log was last looked at. */
    val activityBadge: Int,
    /** The log of the connection, newest first. */
    val activity: List<ActivityEntry>,
    val filter: ActivityFilter,
    /** Null while the settings are closed or not read yet. */
    val settings: SettingsUiState?,
    /** Null while the own words of the content filter are closed. */
    val ownWords: OwnWordsUiState? = null,
    /** The user's own profile for the header; null until it was read. */
    val profile: OwnProfile? = null,
    /** Null while the editor is closed. */
    val profileEdit: ProfileEditUiState? = null,
    /** The name of the app theme for the Themes row; null until the themes were read. */
    val themeName: String? = null,
    /** Null while the themes screen is closed or the themes have not been read. */
    val themes: ThemesUiState? = null,
    /** The version on the "About Mumcord" row. */
    val appVersion: String = "",
    /** Null while the About screen is closed. */
    val about: AboutUiState? = null,
    /** Null while the licences screen is closed. */
    val licences: Licences? = null,
    /** Null while the crash reports are closed. */
    val crashReports: CrashLocal? = null,
)

/** What the profile and theme screens add to the More tab; kept apart from [MoreLocal]. */
data class MoreExtras(
    val profile: OwnProfile? = null,
    val profileEdit: ProfileEdit? = null,
    val themes: ThemesLocal = ThemesLocal(),
    /** Null where no About screen exists (screenshots of other screens). */
    val about: AboutLocal? = null,
    val crashes: CrashLocal = CrashLocal(),
)

/**
 * The More tab as a value; with [fromServerList] and no server shown, the server list's More
 * screen. Null while neither is shown.
 */
fun moreUiState(
    session: SessionState,
    local: MoreLocal,
    serverName: String,
    output: OutputState,
    senderOnly: Boolean,
    extras: MoreExtras = MoreExtras(),
    languageChoice: Boolean = false,
    fromServerList: Boolean = false,
    voiceQuality: VoiceQualityUi? = null,
): MoreUiState? {
    val connected = session.showsServer
    if (!connected && !fromServerList) return null
    val mobile = session.mobileSettings
    val app = session.appSettings
    val settings = if (local.page == MorePage.Settings && mobile != null && app != null) {
        SettingsUiState(
            mobile = mobile,
            app = app,
            talkMode = session.talkMode,
            voiceQuality = voiceQuality,
            // Which outputs the phone has is only known while a voice session runs, so
            // "Default audio output" waits for one.
            hasEarpiece = connected && output.available.any { it.kind == OutputKind.Earpiece },
            connected = connected,
            senderOnly = senderOnly,
            sheet = local.sheet,
            previewCacheCleared = local.previewCacheCleared,
            languageChoice = languageChoice,
            toneNames = local.toneNames,
            contentFilter = session.contentFilter ?: CONTENT_FILTER_OFF,
        )
    } else {
        null
    }
    return MoreUiState(
        page = local.page,
        connected = connected,
        serverName = serverName,
        activityBadge = if (local.page == MorePage.Activity) 0 else unseenActivity(session.activity, local.seenActivityId),
        activity = session.activity,
        filter = local.filter,
        settings = settings,
        ownWords = if (local.page == MorePage.OwnWords) {
            OwnWordsUiState((session.contentFilter ?: CONTENT_FILTER_OFF).ownWords, local.wordDraft, local.wordRefused, local.importWords?.size)
        } else {
            null
        },
        // The profile lives on the server.
        profile = extras.profile.takeIf { connected },
        profileEdit = if (connected && local.page == MorePage.EditProfile) {
            extras.profile?.let { own -> extras.profileEdit?.let { profileEditUiState(own, it) } }
        } else {
            null
        },
        themeName = appThemeName(session),
        themes = if (local.page == MorePage.Themes) themesUiState(session, extras.themes, serverName) else null,
        appVersion = extras.about?.info?.appVersion.orEmpty(),
        about = extras.about?.takeIf { local.page == MorePage.About }?.let(::aboutUiState),
        licences = extras.about?.takeIf { local.page == MorePage.Licences }?.licences,
        crashReports = extras.crashes.takeIf { local.page == MorePage.CrashReports },
    )
}
