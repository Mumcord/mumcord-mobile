// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge

/// What the More tab shows: its list, or one of the screens it leads to.
enum MorePage: Equatable {
    case main
    case activity
    case settings
    /// The own words of the content filter (FR-5.152), opened from the settings.
    case ownWords
    case editProfile
    case themes
    /// About Mumcord (FR-5.100); `AboutController` holds what it shows.
    case about
    /// The third-party licences, opened from About.
    case licences
    /// The saved crash reports (FR-5.103), opened from About; `CrashController` holds what they show.
    case crashReports
}

/// The choices of the settings that open a sheet.
enum SettingsSheet: Equatable {
    case talkMode
    case defaultOutput
    case historyAge
    case previewCache
    case noiseSuppression
    /// The skin tone of emoji (FR-5.123).
    case skinTone
}

/// The days after which chat history is deleted, as the desktop app offers them; nil keeps it.
let historyAgeDays: [UInt32?] = [nil, 7, 30, 90, 365]

/// The days after which cached link previews are deleted, as the desktop app offers them; nil keeps them.
let previewCacheDays: [UInt32?] = [1, 7, 30, nil]

/// What the user did on the More tab; everything else follows from the engine.
struct MoreLocal: Equatable {
    var page = MorePage.main
    var filter = ActivityFilter.all
    /// The newest activity entry when the log was last looked at; nil before that.
    var seenActivityId: UInt64?
    var sheet: SettingsSheet?
    /// The names of skin tone 1 … 5 in the app's language, read when their sheet opens.
    var toneNames: [String] = []
    /// The bytes "Clear now" freed, said under it until the settings close.
    var previewCacheCleared: UInt64?
    /// The word typed on the own words page, not added yet.
    var wordDraft = ""
    /// The bridge refused the typed word (too long, or no letter in it).
    var wordRefused = false
    /// "Import standard list" asks to confirm: the words it would add; nil while not asked.
    var importWords: [String]?
}

/// The content filter after a fresh install: off, no own words.
let contentFilterOff = ContentFilterSettings(enabled: false, ownWords: [])

/// "Own words" of the content filter (FR-5.152): the list and the word being typed.
struct OwnWordsUiState: Equatable {
    let words: [String]
    let draft: String
    let refused: Bool
    /// How many words "Import standard list" would add, while it asks to confirm; else nil.
    var importCount: Int?

    /// Adding needs a word, and one that is not in the list yet.
    var canAdd: Bool {
        let word = draft.trimmingCharacters(in: .whitespaces)
        return !word.isEmpty && !words.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    }
}

/// The settings screen (mockup `16-settings`).
struct SettingsUiState: Equatable {
    let mobile: MobileSettings
    let app: AppSettings
    let talkMode: TalkMode
    /// Noise suppression, bitrate, Music quality and low-latency mode; nil while they are
    /// being read: the rows wait for them.
    let voiceQuality: VoiceQualityUi?
    /// "Earpiece" is only offered on a phone that has one.
    let hasEarpiece: Bool
    /// False on the server list's More screen: the microphone level only moves while the voice
    /// runs, so its row is left out there.
    let connected: Bool
    let senderOnly: Bool
    let sheet: SettingsSheet?
    var previewCacheCleared: UInt64?
    var toneNames: [String] = []
    /// "Hide offensive words" and the own words; off until read.
    var contentFilter = contentFilterOff
}

struct MoreUiState: Equatable {
    let page: MorePage
    /// False for the server list's More screen, which shows only what works without a server:
    /// no profile, activity, blocked people or Disconnect.
    let connected: Bool
    let serverName: String
    /// Entries by others since the log was last looked at.
    let activityBadge: Int
    /// The log of the connection, newest first.
    let activity: [ActivityEntry]
    let filter: ActivityFilter
    /// Nil while the settings are closed or not read yet.
    let settings: SettingsUiState?
    /// Nil while the own words of the content filter are closed.
    var ownWords: OwnWordsUiState?
    /// The user's own profile for the card at the top; nil until it was read.
    var profile: OwnProfile?
    /// Nil while the editor is closed.
    var profileEdit: ProfileEditUiState?
    /// The name of the app theme for the Themes row; nil until the themes were read.
    var themeName: String?
    /// Nil while the themes screen is closed or the themes have not been read.
    var themes: ThemesUiState?
}

/// What the profile and theme screens add to the More tab; kept apart from `MoreLocal`.
struct MoreExtras: Equatable {
    var profile: OwnProfile?
    var profileEdit: ProfileEdit?
    var themes = ThemesLocal()
}

/// The More tab as a value; with `fromServerList` and no server shown, the server list's More
/// screen. Nil while neither is shown.
func moreUiState(
    session: SessionState,
    local: MoreLocal,
    serverName: String,
    output: OutputState,
    senderOnly: Bool,
    extras: MoreExtras = MoreExtras(),
    fromServerList: Bool = false,
    voiceQuality: VoiceQualityUi? = nil
) -> MoreUiState? {
    let connected = session.showsServer
    guard connected || fromServerList else { return nil }
    var settings: SettingsUiState?
    if local.page == .settings, let mobile = session.mobileSettings, let app = session.appSettings {
        settings = SettingsUiState(
            mobile: mobile,
            app: app,
            talkMode: session.talkMode,
            voiceQuality: voiceQuality,
            // Which outputs the phone has is only known while a voice session runs, so
            // "Default audio output" waits for one.
            hasEarpiece: connected && output.available.contains { $0.kind == .earpiece },
            connected: connected,
            senderOnly: senderOnly,
            sheet: local.sheet,
            previewCacheCleared: local.previewCacheCleared,
            toneNames: local.toneNames,
            contentFilter: session.contentFilter ?? contentFilterOff
        )
    }
    return MoreUiState(
        page: local.page,
        connected: connected,
        serverName: serverName,
        activityBadge: local.page == .activity ? 0 : unseenActivity(session.activity, seenId: local.seenActivityId),
        activity: session.activity,
        filter: local.filter,
        settings: settings,
        ownWords: local.page == .ownWords
            ? OwnWordsUiState(
                words: (session.contentFilter ?? contentFilterOff).ownWords,
                draft: local.wordDraft,
                refused: local.wordRefused,
                importCount: local.importWords?.count
            )
            : nil,
        // The profile lives on the server.
        profile: connected ? extras.profile : nil,
        profileEdit: connected && local.page == .editProfile
            ? extras.profile.flatMap { own in extras.profileEdit.map { profileEditUiState(own: own, edit: $0) } }
            : nil,
        themeName: appThemeName(session),
        themes: local.page == .themes ? themesUiState(session: session, local: extras.themes, serverName: serverName) : nil
    )
}
