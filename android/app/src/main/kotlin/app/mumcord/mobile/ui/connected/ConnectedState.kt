// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.ui.streams.StreamKey
import app.mumcord.mobile.ui.streams.key
import app.mumcord.mobile.bridge.Person
import app.mumcord.mobile.bridge.PersonBot
import app.mumcord.mobile.bridge.ServerInfo
import app.mumcord.mobile.bridge.WhisperTarget
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.ChannelNode
import app.mumcord.mobile.session.ConnectionPhase
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.UnsupportedHint

/** The four areas of the connected app, in the order of the bottom tab bar. */
enum class ConnectedTab { Channels, Chat, Messages, More }

/** One line of the channel list: the tree flattened in display order. */
sealed interface ChannelListRow {
    val depth: Int

    /**
     * @param peopleCount the people directly in the channel, also while a search hides some.
     * @param expanded true or false for a channel that can be folded, null when it has nothing
     *   to fold or a search decides what is visible.
     * @param locked the channel is restricted, so joining may ask for a password.
     */
    data class ChannelItem(
        val id: UInt,
        val name: String,
        override val depth: Int,
        val peopleCount: Int,
        val current: Boolean,
        val locked: Boolean,
        val expanded: Boolean?,
    ) : ChannelListRow

    data class PersonItem(
        val session: UInt,
        val name: String,
        override val depth: Int,
        val isSelf: Boolean,
        val talking: Boolean,
        val locallyMuted: Boolean,
        val state: PersonFlags,
        val badge: PersonBadge = PersonBadge.None,
    ) : ChannelListRow

    /**
     * "Bots on this server (N)" below the tree (desktop issue #458). [expanded] is null while a
     * search decides what is visible.
     */
    data class BotsHeader(val count: Int, val expanded: Boolean?) : ChannelListRow {
        override val depth: Int = 0
    }

    /**
     * A bot under "Bots on this server". [channelName] is where it is, also for a bot that is
     * listed nowhere else; [modules] what it runs, in the desktop's order. Untrusted text.
     */
    data class BotItem(
        val session: UInt,
        val name: String,
        val channelName: String?,
        val modules: List<String>,
        val talking: Boolean,
    ) : ChannelListRow {
        override val depth: Int = 0
    }

    /** The tile of a person's screen share or camera, under that person (FR-5.70). */
    data class StreamItem(val key: StreamKey, override val depth: Int) : ChannelListRow
}

/**
 * What stands after a person's name, as on the desktop: the "Bot" badge for bots (desktop issue
 * #458), otherwise the Mumcord badge for people who use Mumcord, the user included (FR-1.61).
 */
enum class PersonBadge { None, Mumcord, Bot }

fun Person.badge(): PersonBadge = when {
    bot != null -> PersonBadge.Bot
    usesMumcord -> PersonBadge.Mumcord
    else -> PersonBadge.None
}

/** What the state icons of a person show. Being deafened by the server counts as deafened. */
data class PersonFlags(
    val muted: Boolean = false,
    val deafened: Boolean = false,
    val serverMuted: Boolean = false,
    val streaming: Boolean = false,
    val camera: Boolean = false,
)

private fun Person.flags() = PersonFlags(
    muted = selfMuted,
    deafened = selfDeafened || serverDeafened,
    serverMuted = serverMuted,
    streaming = streaming,
    camera = camera,
)

/**
 * The visible lines of the tree. The root channel comes first and its sub-channels follow on
 * the same level, as in the desktop app; deeper channels are indented one step per level.
 * People of a channel come before its sub-channels. A collapsed channel hides both.
 *
 * A non-blank [query] filters by name, ignoring case: a person shows when the name matches, a
 * channel when its name matches or something inside it shows. Collapsing is ignored meanwhile,
 * so a match is never hidden.
 *
 * The [bots] follow under "Bots on this server", folded unless [botsOpen]; a search shows the
 * bots whose name matches. [channelNames] names the channel each bot is in.
 */
fun channelRows(
    root: ChannelNode?,
    selfChannelId: UInt?,
    collapsed: Set<UInt>,
    query: String = "",
    streams: List<StreamKey> = emptyList(),
    bots: List<Person> = emptyList(),
    botsOpen: Boolean = false,
    channelNames: (UInt) -> String? = { null },
): List<ChannelListRow> {
    root ?: return emptyList()
    val needle = query.trim()
    val searching = needle.isNotEmpty()
    val shown = if (searching) root.filtered(needle) else root
    val counts = buildMap { root.collectCounts(this) }
    val tree = if (shown == null) emptyList() else treeRows(shown, selfChannelId, collapsed, searching, streams, counts)
    val listedBots = if (searching) bots.filter { it.name.contains(needle, ignoreCase = true) } else bots
    if (listedBots.isEmpty()) return tree
    val open = searching || botsOpen
    return tree + ChannelListRow.BotsHeader(listedBots.size, if (searching) null else botsOpen) +
        if (open) listedBots.map { it.botItem(channelNames(it.channelId)) } else emptyList()
}

private fun Person.botItem(channelName: String?) = ChannelListRow.BotItem(
    session = session,
    name = name,
    channelName = channelName,
    modules = bot?.modules.orEmpty(),
    talking = talking,
)

private fun treeRows(
    shown: ChannelNode,
    selfChannelId: UInt?,
    collapsed: Set<UInt>,
    searching: Boolean,
    streams: List<StreamKey>,
    counts: Map<UInt, Int>,
): List<ChannelListRow> {
    return buildList {
        fun add(node: ChannelNode, level: Int) {
            val channel = node.channel
            // The root and its sub-channels share the first level.
            val depth = (level - 1).coerceAtLeast(0)
            val foldable = node.people.isNotEmpty() || node.children.isNotEmpty()
            val open = searching || channel.id !in collapsed
            add(
                ChannelListRow.ChannelItem(
                    id = channel.id,
                    name = channel.name,
                    depth = depth,
                    peopleCount = counts[channel.id] ?: 0,
                    current = channel.id == selfChannelId,
                    locked = channel.restricted,
                    expanded = if (foldable && !searching) open else null,
                ),
            )
            if (!open) return
            node.people.forEach {
                add(
                    ChannelListRow.PersonItem(
                        session = it.session,
                        name = it.name,
                        depth = depth + 1,
                        isSelf = it.isSelf,
                        talking = it.talking,
                        locallyMuted = it.locallyMuted,
                        state = it.flags(),
                        badge = it.badge(),
                    ),
                )
                streams.filter { stream -> stream.session == it.session }
                    .forEach { stream -> add(ChannelListRow.StreamItem(stream, depth + 1)) }
            }
            node.children.forEach { add(it, level + 1) }
        }
        add(shown, 0)
    }
}

private fun ChannelNode.collectCounts(into: MutableMap<UInt, Int>) {
    into[channel.id] = people.size
    children.forEach { it.collectCounts(into) }
}

private fun ChannelNode.filtered(needle: String): ChannelNode? {
    val matchingPeople = people.filter { it.name.contains(needle, ignoreCase = true) }
    val matchingChildren = children.mapNotNull { it.filtered(needle) }
    val matches = channel.name.contains(needle, ignoreCase = true)
    return if (matches || matchingPeople.isNotEmpty() || matchingChildren.isNotEmpty()) {
        copy(people = matchingPeople, children = matchingChildren)
    } else {
        null
    }
}

/** What the user did on the connected screens; everything else follows from the session. */
data class ConnectedLocal(
    val tab: ConnectedTab = ConnectedTab.Channels,
    val collapsed: Set<UInt> = emptySet(),
    val searching: Boolean = false,
    val query: String = "",
    /** "Bots on this server" is unfolded; folded at first, as on the desktop. */
    val botsOpen: Boolean = false,
    /** The person whose sheet is open. */
    val personSession: UInt? = null,
    /** The slider position while it is moved, before the engine reports the new volume. */
    val volumeDraft: Int? = null,
    /** The channel whose menu is open. */
    val menuChannelId: UInt? = null,
    /** The channel password being typed. */
    val password: String = "",
    /** The full voice view covers the screen. */
    val voiceOpen: Boolean = false,
    /** The hold-to-talk button is down. */
    val talkHeld: Boolean = false,
    /** Who the whisper bar is for, while it is shown. */
    val whisperTarget: WhisperTarget? = null,
    /** The hold-to-whisper button is down. */
    val whisperHeld: Boolean = false,
    /** The choice of the audio output is open. */
    val outputOpen: Boolean = false,
    /** The moderation step that replaced the person sheet: move, kick or ban. */
    val moderation: ModerationLocal? = null,
    /** The screen is laid out in two columns, as the shell last measured it. */
    val twoColumns: Boolean = false,
    /** The server menu at the top of the Channels tab is open. */
    val serverMenuOpen: Boolean = false,
    /** The server info is open (FR-5.134). */
    val serverInfoOpen: Boolean = false,
    /** The server info as last read; null until it was read. */
    val serverInfo: ServerInfo? = null,
    /** The connection info replaced the person sheet it was opened from (FR-5.134). */
    val connectionInfoOpen: Boolean = false,
) {
    /** The channel chat is on screen: its own tab, or beside the channels in two columns. */
    val showsChannelChat: Boolean
        get() = tab == ConnectedTab.Chat || twoColumns && tab == ConnectedTab.Channels
}

/** The sheet over the connected screens. At most one at a time. */
sealed interface ConnectedSheet {
    data class ChannelPassword(val channelName: String, val wrong: Boolean, val password: String) : ConnectedSheet

    data class PersonSheet(
        val session: UInt,
        val name: String,
        val channelName: String,
        val volumePercent: Int,
        val locallyMuted: Boolean,
        val state: PersonFlags,
        val moderation: ModerationRows = ModerationRows(),
        val badge: PersonBadge = PersonBadge.None,
        /** Set for a bot: its software and what it does, for the line under the name. */
        val bot: PersonBot? = null,
    ) : ConnectedSheet

    /** Moving, kicking or banning the person of the person sheet. */
    data class Moderation(val sheet: ModerationSheet) : ConnectedSheet

    /** [expanded] as in [ChannelListRow.ChannelItem]; [canJoin] is false for the own channel. */
    data class ChannelMenu(val id: UInt, val name: String, val expanded: Boolean?, val canJoin: Boolean) : ConnectedSheet

    /** Why the microphone is needed, before the system asks for it. */
    data object Microphone : ConnectedSheet

    /** What the session's notification is for, before the system asks for it. */
    data object Notifications : ConnectedSheet

    /** "Loudspeaker or earpiece?", asked with the first connection without a headset. */
    data object OutputQuestion : ConnectedSheet

    /** The choice of the audio output, opened from the voice view. */
    data class AudioOutput(val rows: List<OutputRow>) : ConnectedSheet

    /** The server menu at the top of the Channels tab (decision D-19). */
    data class ServerMenu(val serverName: String) : ConnectedSheet

    /** The server info; [sections] is null while it is being read. */
    data class ServerInfoSheet(val sections: ServerInfoSections?) : ConnectedSheet

    /**
     * A person's connection info; [rows] is null until the server answered. [name] is
     * untrusted text.
     */
    data class ConnectionInfo(val name: String, val rows: List<ConnectionRow>?) : ConnectedSheet
}

/** A refusal by the server; [channelName] and [detail] are untrusted text. */
data class DeniedBanner(val channelName: String?, val detail: String)

data class ConnectedUiState(
    val tab: ConnectedTab,
    val serverName: String,
    val peopleOnline: Int,
    val rows: List<ChannelListRow>,
    val searching: Boolean,
    val query: String,
    val reconnecting: ConnectionPhase.Reconnecting?,
    val denied: DeniedBanner?,
    val hints: List<UnsupportedHint>,
    /** [MicrophoneNotice.Denied] or [MicrophoneNotice.Blocked] while the others cannot hear the user. */
    val microphone: MicrophoneNotice,
    /** The voice bar and the full voice view; null while the user's own entry is unknown. */
    val voice: VoiceUiState?,
    val sheet: ConnectedSheet?,
    /** See [ConnectedLocal.showsChannelChat]. */
    val showsChannelChat: Boolean = tab == ConnectedTab.Chat,
)

/** The connected screens as a value, or null while no server is shown. */
fun connectedUiState(
    session: SessionState,
    local: ConnectedLocal,
    serverName: String,
    microphone: MicrophoneNotice = MicrophoneNotice.None,
    explainNotifications: Boolean = false,
    output: OutputState = OutputState(),
    askOutput: Boolean = false,
): ConnectedUiState? {
    val server = session.server?.takeIf { session.showsServer } ?: return null
    val rows = channelRows(
        server.root,
        server.selfChannelId,
        local.collapsed,
        if (local.searching) local.query else "",
        streams = session.streams.map { it.key },
        bots = server.bots,
        botsOpen = local.botsOpen,
        channelNames = { server.channels[it]?.name },
    )

    val prompt = session.channelPassword
    val person = local.personSession?.let(server.people::get)
    val moderation = local.moderation?.takeIf { it.session == person?.session }
    val menuChannel = local.menuChannelId?.let(server.channels::get)
    val outputUi = outputUiState(output)
    val sheet = when {
        // The server waits for the password, so this question comes first.
        prompt != null -> ConnectedSheet.ChannelPassword(
            channelName = server.channels[prompt.channelId]?.name.orEmpty(),
            wrong = prompt.wrong,
            password = local.password,
        )
        // Asked when talking first becomes possible; it closes what the user had open, so
        // there is never more than one sheet.
        microphone == MicrophoneNotice.Explain -> ConnectedSheet.Microphone
        // Asked once the first session runs, after the microphone.
        explainNotifications -> ConnectedSheet.Notifications
        // Asked once the voice plays somewhere, after the two permissions.
        askOutput -> ConnectedSheet.OutputQuestion
        local.outputOpen && outputUi != null -> ConnectedSheet.AudioOutput(outputUi.rows)
        person != null && moderation != null -> ConnectedSheet.Moderation(moderationSheet(server, person, moderation))
        person != null && local.connectionInfoOpen -> ConnectedSheet.ConnectionInfo(
            name = person.name,
            rows = session.personConnections[person.session]?.let(::connectionRows),
        )
        person != null -> ConnectedSheet.PersonSheet(
            session = person.session,
            name = person.name,
            channelName = server.channels[person.channelId]?.name.orEmpty(),
            volumePercent = local.volumeDraft ?: person.localVolume.toInt(),
            locallyMuted = person.locallyMuted,
            state = person.flags(),
            moderation = server.moderationRows(person),
            badge = person.badge(),
            bot = person.bot,
        )
        menuChannel != null -> ConnectedSheet.ChannelMenu(
            id = menuChannel.id,
            name = menuChannel.name,
            expanded = rows.filterIsInstance<ChannelListRow.ChannelItem>()
                .firstOrNull { it.id == menuChannel.id }?.expanded,
            canJoin = menuChannel.id != server.selfChannelId,
        )
        local.serverInfoOpen -> ConnectedSheet.ServerInfoSheet(local.serverInfo?.let { serverInfoSections(serverName, it) })
        local.serverMenuOpen -> ConnectedSheet.ServerMenu(serverName)
        else -> null
    }
    return ConnectedUiState(
        tab = local.tab,
        serverName = serverName,
        peopleOnline = server.listedPeople,
        rows = rows,
        searching = local.searching,
        query = local.query,
        reconnecting = session.phase as? ConnectionPhase.Reconnecting,
        denied = session.denied?.let { denied ->
            DeniedBanner(denied.channelId?.let(server.channels::get)?.name, denied.detail)
        },
        hints = session.hints,
        microphone = microphone.takeIf { it == MicrophoneNotice.Denied || it == MicrophoneNotice.Blocked }
            ?: MicrophoneNotice.None,
        voice = voiceUiState(session, server, local, serverName, microphone, output.current),
        sheet = sheet,
        showsChannelChat = local.showsChannelChat,
    )
}
