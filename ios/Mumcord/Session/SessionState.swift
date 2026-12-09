// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge

/// Everything the screens need to know about the one connection, as an immutable value.
struct SessionState: Equatable {
    var phase: ConnectionPhase = .idle
    var certificatePrompt: CertificatePromptState?
    var server: ServerModel?
    /// The server list in its saved order; empty until `serversLoaded`.
    var servers: [SavedServer] = []
    var serversLoaded = false
    /// Every identity, the default one first; nil until they were read.
    var identities: [Identity]?
    /// The saved server of the current connection or attempt. It stays set after a failure, so
    /// the error can name the server and "Try again" knows where to connect.
    var activeServerId: Int64?
    /// The channel whose password the server asks for, until it is typed or given up.
    var channelPassword: ChannelPasswordPrompt?
    /// The latest thing the server refused, until it is put away.
    var denied: DeniedAction?
    /// How often the engine ended a whisper by itself (the person left, the connection dropped).
    /// The whisper bar closes each time it grows.
    var whispersEnded = 0
    /// Things the app cannot show, newest last; see `withHint`.
    var hints: [UnsupportedHint] = []
    /// The saved talk mode; voice activity until the engine has been asked.
    var talkMode = TalkMode.voiceActivity
    /// The phone settings as the engine keeps them; nil until they have been read.
    var mobileSettings: MobileSettings?
    /// The settings shared with the desktop's settings model; nil until they have been read.
    var appSettings: AppSettings?
    /// The activity log of the connection (Spec 11), newest first, at most `maxActivity`.
    var activity: [ActivityEntry] = []
    /// Which of the phone's speaker and microphone the engine needs right now.
    var audio = AudioWanted(capture: false, playback: false)
    /// The screen shares and cameras of the people in the user's channel, as the bridge last
    /// sent them.
    var streams: [Stream] = []
    /// The engine waits for the answer to "Allow direct connections?" (a stream needs it).
    var directConnectionsQuestion = false
    /// The user's own camera as the engine last reported it (FR-5.74).
    var ownCamera = cameraOff
    /// The appearance mode and the themes; nil until they have been read.
    var themes: ThemeSettings?
    /// The themes that come with the app, Mumcord first; read with `themes`.
    var builtInThemes: [Theme] = []
    /// How often the user's own comment or avatar may have changed on the shown server; the
    /// profile is read again each time it grows.
    var ownProfileChanges = 0
    /// How often what the server info shows may have changed; an open server info is read again
    /// each time it grows (FR-5.134).
    var serverInfoChanges = 0
    /// Counts `VoiceSettingsChanged`: the voice settings are read again when it moves.
    var voiceSettingsChanges = 0
    /// The connection figures the server last sent per person, by session (FR-5.134).
    var personConnections: [UInt32: PersonConnection] = [:]
    /// "Hide offensive words" and the own words (FR-5.151, FR-5.152); nil until read.
    var contentFilter: ContentFilterSettings?
    /// How often the content filter changed. The bridge masks what it hands out, so shown
    /// chats, conversations and previews are read again each time it grows.
    var contentFilterChanges = 0

    /// True once the server's channels are known and the connection is still alive.
    var showsServer: Bool {
        guard server != nil else { return false }
        switch phase {
        case .connected, .reconnecting: return true
        default: return false
        }
    }

    /// True while a connection exists or is being made, so no new one may be started.
    var isBusy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }
}

enum ConnectionPhase: Equatable {
    case idle
    case connecting
    case connected
    case reconnecting(Reconnecting)
    case failed(ConnectionError)
}

struct Reconnecting: Equatable {
    let attempt: Int
    let maxAttempts: Int
}

/// The certificate question waiting for an answer. `previousFingerprint` is set when a server
/// that was trusted before now presents a different certificate.
struct CertificatePromptState: Equatable {
    let fingerprint: String
    let previousFingerprint: String?

    var isChanged: Bool { previousFingerprint != nil }
}

/// The server's channels and people as the engine reported them, plus the tree derived from
/// them. The tree is built when the value is created, which happens off the main thread.
struct ServerModel: Equatable {
    let selfSession: UInt32
    let channels: [UInt32: Channel]
    let people: [UInt32: Person]
    /// Bots that never talk are left out of the tree; they are listed in `bots` only.
    let root: ChannelNode?
    /// Everybody the channel list counts and shows: all people but the bots that never talk.
    let listedPeople: Int
    /// "Bots on this server", see `serverBots`.
    let bots: [Person]

    init(selfSession: UInt32, channels: [UInt32: Channel], people: [UInt32: Person]) {
        self.selfSession = selfSession
        self.channels = channels
        self.people = people
        root = buildChannelTree(channels: channels.values, people: people.values.filter { !$0.isHiddenBot })
        listedPeople = people.values.count { !$0.isHiddenBot }
        bots = serverBots(people.values)
    }

    /// The channel the user is in, or nil while the server has not said.
    var selfChannelId: UInt32? { people[selfSession]?.channelId }

    /// The names from below the root channel down to the user's own channel, as a connection
    /// takes them to enter that channel; empty in the root channel or while it is unknown.
    func selfChannelPath() -> [String] {
        var path: [String] = []
        var channel = selfChannelId.flatMap { channels[$0] }
        // The number of channels bounds the walk should the server ever send a loop.
        for _ in 0..<channels.count {
            guard let current = channel else { break }
            guard let parent = current.parentId else { return path }
            path.insert(current.name, at: 0)
            channel = channels[parent]
        }
        return path
    }

    func with(channels: [UInt32: Channel]) -> ServerModel {
        ServerModel(selfSession: selfSession, channels: channels, people: people)
    }

    func with(people: [UInt32: Person]) -> ServerModel {
        ServerModel(selfSession: selfSession, channels: channels, people: people)
    }
}

/// `wrong` is true after the server refused the typed password, so the sheet can say so.
struct ChannelPasswordPrompt: Equatable {
    let channelId: UInt32
    let wrong: Bool
}

/// A refusal by the server. `detail` is the server's own text and therefore untrusted.
struct DeniedAction: Equatable {
    let channelId: UInt32?
    let detail: String
}

enum UnsupportedKind: Equatable {
    case watchTogether
    case pluginContent
}

/// Something a person did that this app cannot show (FR-5.14). `personName` is untrusted text.
/// `id` tells two hints of the same kind by the same person apart.
struct UnsupportedHint: Equatable, Identifiable {
    let id: Int64
    let personName: String
    let kind: UnsupportedKind
}

/// As many entries as the bridge keeps for a connection.
let maxActivity = 200

/// How many hints stay visible; older ones make room so the list stays calm.
let maxHints = 3

extension SessionState {
    func withHint(_ hint: UnsupportedHint) -> SessionState {
        var next = self
        next.hints = Array((hints + [hint]).suffix(maxHints))
        return next
    }
}

/// The own camera while it is off and nothing went wrong.
let cameraOff = OwnCamera(state: .off, problem: nil, viewers: 0, paused: false)
