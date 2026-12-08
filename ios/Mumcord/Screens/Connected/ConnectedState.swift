// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

/// The four areas of the connected app, in the order of the bottom tab bar.
enum ConnectedTab: Int, CaseIterable {
    case channels
    case chat
    case messages
    case more
}

/// One line of the channel list: the tree flattened in display order.
enum ChannelListRow: Equatable, Identifiable {
    case channel(ChannelItem)
    case person(PersonItem)
    /// "Bots on this server (N)" below the tree (desktop issue #458). `expanded` is nil while a
    /// search decides what is visible.
    case botsHeader(count: Int, expanded: Bool?)
    /// A bot under "Bots on this server".
    case bot(BotItem)
    /// The tile of a person's screen share or camera, under that person (FR-5.70).
    case stream(StreamKey, depth: Int)

    var id: String {
        switch self {
        case .channel(let item): "channel-\(item.id)"
        case .person(let item): "person-\(item.session)"
        case .botsHeader: "bots-header"
        case .bot(let item): "bot-\(item.session)"
        case .stream(let key, _): "stream-\(key.session)-\(key.kind)"
        }
    }

    var depth: Int {
        switch self {
        case .channel(let item): item.depth
        case .person(let item): item.depth
        case .stream(_, let depth): depth
        case .botsHeader, .bot: 0
        }
    }
}

struct ChannelItem: Equatable {
    let id: UInt32
    let name: String
    let depth: Int
    /// The people directly in the channel, also while a search hides some.
    let peopleCount: Int
    let current: Bool
    /// The channel is restricted, so joining may ask for a password.
    let locked: Bool
    /// True or false for a channel that can be folded, nil when it has nothing to fold or a
    /// search decides what is visible.
    let expanded: Bool?
}

struct PersonItem: Equatable {
    let session: UInt32
    let name: String
    let depth: Int
    let isSelf: Bool
    let talking: Bool
    let locallyMuted: Bool
    let state: PersonFlags
    var badge = PersonBadge.none
}

/// A bot under "Bots on this server". `channelName` is where it is, also for a bot that is listed
/// nowhere else; `modules` what it runs, in the desktop's order. Untrusted text.
struct BotItem: Equatable {
    let session: UInt32
    let name: String
    let channelName: String?
    let modules: [String]
    let talking: Bool
}

/// What stands after a person's name, as on the desktop: the "Bot" badge for bots (desktop issue
/// #458), otherwise the Mumcord badge for people who use Mumcord, the user included (FR-1.61).
enum PersonBadge: Equatable {
    case none
    case mumcord
    case bot
}

extension Person {
    var badge: PersonBadge {
        if bot != nil { return .bot }
        return usesMumcord ? .mumcord : .none
    }
}

/// What the state icons of a person show. Being deafened by the server counts as deafened.
struct PersonFlags: Equatable {
    var muted = false
    var deafened = false
    var serverMuted = false
    var streaming = false
    var camera = false
}

private extension Person {
    var flags: PersonFlags {
        PersonFlags(
            muted: selfMuted,
            deafened: selfDeafened || serverDeafened,
            serverMuted: serverMuted,
            streaming: streaming,
            camera: camera
        )
    }
}

/// The visible lines of the tree. The root channel comes first and its sub-channels follow on
/// the same level, as in the desktop app; deeper channels are indented one step per level.
/// People of a channel come before its sub-channels. A collapsed channel hides both.
///
/// A non-blank `query` filters by name, ignoring case: a person shows when the name matches, a
/// channel when its name matches or something inside it shows. Collapsing is ignored meanwhile,
/// so a match is never hidden.
///
/// The tiles of `streams` follow the person who shares them.
///
/// The `bots` follow under "Bots on this server", folded unless `botsOpen`; a search shows the
/// bots whose name matches. `channelNames` names the channel each bot is in.
func channelRows(
    root: ChannelNode?,
    selfChannelId: UInt32?,
    collapsed: Set<UInt32>,
    query: String = "",
    streams: [StreamKey] = [],
    bots: [Person] = [],
    botsOpen: Bool = false,
    channelNames: (UInt32) -> String? = { _ in nil }
) -> [ChannelListRow] {
    guard let root else { return [] }
    let needle = query.trimmed
    let searching = !needle.isEmpty
    var rows: [ChannelListRow] = []
    if let shown = searching ? root.filtered(needle) : root {
        rows = treeRows(shown, root: root, selfChannelId: selfChannelId, collapsed: collapsed, searching: searching, streams: streams)
    }
    let listedBots = searching ? bots.filter { $0.name.localizedCaseInsensitiveContains(needle) } : bots
    guard !listedBots.isEmpty else { return rows }
    rows.append(.botsHeader(count: listedBots.count, expanded: searching ? nil : botsOpen))
    if searching || botsOpen {
        rows += listedBots.map { bot in
            .bot(BotItem(
                session: bot.session,
                name: bot.name,
                channelName: channelNames(bot.channelId),
                modules: bot.bot?.modules ?? [],
                talking: bot.talking
            ))
        }
    }
    return rows
}

private func treeRows(
    _ shown: ChannelNode,
    root: ChannelNode,
    selfChannelId: UInt32?,
    collapsed: Set<UInt32>,
    searching: Bool,
    streams: [StreamKey]
) -> [ChannelListRow] {
    var counts: [UInt32: Int] = [:]
    root.collectCounts(into: &counts)
    var rows: [ChannelListRow] = []

    func add(_ node: ChannelNode, level: Int) {
        let channel = node.channel
        // The root and its sub-channels share the first level.
        let depth = max(level - 1, 0)
        let foldable = !node.people.isEmpty || !node.children.isEmpty
        let open = searching || !collapsed.contains(channel.id)
        rows.append(.channel(ChannelItem(
            id: channel.id,
            name: channel.name,
            depth: depth,
            peopleCount: counts[channel.id] ?? 0,
            current: channel.id == selfChannelId,
            locked: channel.restricted,
            expanded: foldable && !searching ? open : nil
        )))
        guard open else { return }
        for person in node.people {
            rows.append(.person(PersonItem(
                session: person.session,
                name: person.name,
                depth: depth + 1,
                isSelf: person.isSelf,
                talking: person.talking,
                locallyMuted: person.locallyMuted,
                state: person.flags,
                badge: person.badge
            )))
            for stream in streams where stream.session == person.session {
                rows.append(.stream(stream, depth: depth + 1))
            }
        }
        for child in node.children {
            add(child, level: level + 1)
        }
    }
    add(shown, level: 0)
    return rows
}

private extension ChannelNode {
    func collectCounts(into counts: inout [UInt32: Int]) {
        counts[channel.id] = people.count
        for child in children {
            child.collectCounts(into: &counts)
        }
    }

    func filtered(_ needle: String) -> ChannelNode? {
        let matchingPeople = people.filter { $0.name.localizedCaseInsensitiveContains(needle) }
        let matchingChildren = children.compactMap { $0.filtered(needle) }
        let matches = channel.name.localizedCaseInsensitiveContains(needle)
        guard matches || !matchingPeople.isEmpty || !matchingChildren.isEmpty else { return nil }
        return ChannelNode(channel: channel, people: matchingPeople, children: matchingChildren)
    }
}

/// What the user did on the connected screens; everything else follows from the session.
struct ConnectedLocal: Equatable {
    var tab = ConnectedTab.channels
    var collapsed: Set<UInt32> = []
    var searching = false
    var query = ""
    /// "Bots on this server" is unfolded; folded at first, as on the desktop.
    var botsOpen = false
    /// The person whose sheet is open.
    var personSession: UInt32?
    /// The slider position while it is moved, before the engine reports the new volume.
    var volumeDraft: Int?
    /// The channel whose menu is open.
    var menuChannelId: UInt32?
    /// The channel password being typed.
    var password = ""
    /// The full voice view covers the screen.
    var voiceOpen = false
    /// The hold-to-talk button is down.
    var talkHeld = false
    /// Who the whisper bar is for, while it is shown.
    var whisperTarget: WhisperTarget?
    /// The hold-to-whisper button is down.
    var whisperHeld = false
    /// The choice of the audio output is open.
    var outputOpen = false
    /// The moderation step that replaced the person sheet: move, kick or ban.
    var moderation: ModerationLocal?
    /// The server menu at the top of the Channels tab is open (decision D-19).
    var serverMenuOpen = false
    /// The server info is open (FR-5.134).
    var serverInfoOpen = false
    /// The server info as last read; nil until it was read.
    var serverInfo: ServerInfo?
    /// The connection info replaced the person sheet it was opened from (FR-5.134).
    var connectionInfoOpen = false
}

/// The sheet over the connected screens. At most one at a time.
enum ConnectedSheet: Equatable {
    case channelPassword(channelName: String, wrong: Bool, password: String)
    /// Why the microphone is needed, before the system asks for it.
    case microphone
    /// What notifications are for, before the system asks for them.
    case notifications
    /// "Loudspeaker or earpiece?", asked with the first connection without a headset.
    case outputQuestion
    /// The choice of the audio output, opened from the voice view.
    case audioOutput(rows: [OutputRow])
    case person(PersonSheetState)
    /// Moving, kicking or banning the person of the person sheet.
    case moderation(ModerationSheet)
    /// `expanded` as in `ChannelItem`; `canJoin` is false for the own channel.
    case channelMenu(id: UInt32, name: String, expanded: Bool?, canJoin: Bool)
    /// The server menu at the top of the Channels tab (decision D-19).
    case serverMenu(serverName: String)
    /// The server info; `sections` is nil while it is being read.
    case serverInfo(sections: ServerInfoSections?)
    /// A person's connection info; `rows` is nil until the server answered. `name` is untrusted.
    case connectionInfo(name: String, rows: [ConnectionRow]?)
}

extension ConnectedSheet {
    var isModeration: Bool {
        if case .moderation = self { return true }
        return false
    }
}

struct PersonSheetState: Equatable {
    let session: UInt32
    let name: String
    let channelName: String
    let volumePercent: Int
    let locallyMuted: Bool
    let state: PersonFlags
    var moderation = ModerationRows()
    var badge = PersonBadge.none
    /// Set for a bot: its software and what it does, for the line under the name.
    var bot: PersonBot?
}

/// A refusal by the server; `channelName` and `detail` are untrusted text.
struct DeniedBanner: Equatable {
    let channelName: String?
    let detail: String
}

struct ConnectedUiState: Equatable {
    let tab: ConnectedTab
    let serverName: String
    let peopleOnline: Int
    let rows: [ChannelListRow]
    let searching: Bool
    let query: String
    let reconnecting: Reconnecting?
    let denied: DeniedBanner?
    let hints: [UnsupportedHint]
    /// `denied` or `blocked` while the others cannot hear the user, otherwise `none`.
    let microphone: MicrophoneNotice
    /// The voice bar and the full voice view, or nil while the server has not said who the
    /// user is.
    let voice: VoiceUiState?
    let sheet: ConnectedSheet?
}

/// The connected screens as a value, or nil while no server is shown.
func connectedUiState(
    session: SessionState,
    local: ConnectedLocal,
    serverName: String,
    microphone: MicrophoneNotice = .none,
    explainNotifications: Bool = false,
    output: OutputState = OutputState(),
    askOutput: Bool = false
) -> ConnectedUiState? {
    guard session.showsServer, let server = session.server else { return nil }
    let rows = channelRows(
        root: server.root,
        selfChannelId: server.selfChannelId,
        collapsed: local.collapsed,
        query: local.searching ? local.query : "",
        streams: session.streams.map(\.key),
        bots: server.bots,
        botsOpen: local.botsOpen,
        channelNames: { server.channels[$0]?.name }
    )
    let sheet: ConnectedSheet?
    // The server waits for the password, so this question comes first.
    if let prompt = session.channelPassword {
        sheet = .channelPassword(
            channelName: server.channels[prompt.channelId]?.name ?? "",
            wrong: prompt.wrong,
            password: local.password
        )
    } else if microphone == .explain {
        // Asked when talking first becomes possible; it closes what the user had open, so
        // there is never more than one sheet.
        sheet = .microphone
    } else if explainNotifications {
        // Asked once the first session runs, after the microphone.
        sheet = .notifications
    } else if askOutput {
        // Asked once the voice plays somewhere, after the two permissions.
        sheet = .outputQuestion
    } else if local.outputOpen, let outputUi = outputUiState(output) {
        sheet = .audioOutput(rows: outputUi.rows)
    } else if let person = local.personSession.flatMap({ server.people[$0] }) {
        if let moderation = local.moderation, moderation.session == person.session {
            sheet = .moderation(moderationSheet(server: server, person: person, local: moderation))
        } else if local.connectionInfoOpen {
            sheet = .connectionInfo(name: person.name, rows: session.personConnections[person.session].map(connectionRows))
        } else {
            sheet = .person(PersonSheetState(
                session: person.session,
                name: person.name,
                channelName: server.channels[person.channelId]?.name ?? "",
                volumePercent: local.volumeDraft ?? Int(person.localVolume),
                locallyMuted: person.locallyMuted,
                state: person.flags,
                moderation: server.moderationRows(person),
                badge: person.badge,
                bot: person.bot
            ))
        }
    } else if let menuChannel = local.menuChannelId.flatMap({ server.channels[$0] }) {
        var expanded: Bool?
        for case .channel(let item) in rows where item.id == menuChannel.id {
            expanded = item.expanded
        }
        sheet = .channelMenu(
            id: menuChannel.id,
            name: menuChannel.name,
            expanded: expanded,
            canJoin: menuChannel.id != server.selfChannelId
        )
    } else if local.serverInfoOpen {
        sheet = .serverInfo(sections: local.serverInfo.map { serverInfoSections(serverName: serverName, info: $0) })
    } else if local.serverMenuOpen {
        sheet = .serverMenu(serverName: serverName)
    } else {
        sheet = nil
    }
    var reconnecting: Reconnecting?
    if case .reconnecting(let progress) = session.phase { reconnecting = progress }
    return ConnectedUiState(
        tab: local.tab,
        serverName: serverName,
        peopleOnline: server.listedPeople,
        rows: rows,
        searching: local.searching,
        query: local.query,
        reconnecting: reconnecting,
        denied: session.denied.map { denied in
            DeniedBanner(channelName: denied.channelId.flatMap { server.channels[$0] }?.name, detail: denied.detail)
        },
        hints: session.hints,
        microphone: microphone == .denied || microphone == .blocked ? microphone : .none,
        voice: voiceUiState(
            session: session,
            server: server,
            local: local,
            serverName: serverName,
            microphone: microphone,
            output: output.current
        ),
        sheet: sheet
    )
}
