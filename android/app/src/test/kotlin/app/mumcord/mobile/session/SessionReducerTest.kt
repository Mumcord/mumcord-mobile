// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.ActivityEntry
import app.mumcord.mobile.bridge.ActivityKind
import app.mumcord.mobile.bridge.AppSettings
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChannelPasswordState
import app.mumcord.mobile.bridge.BridgeException
import app.mumcord.mobile.bridge.DefaultOutput
import app.mumcord.mobile.bridge.DirectConnections
import app.mumcord.mobile.bridge.Identity
import app.mumcord.mobile.bridge.MobileSettings
import app.mumcord.mobile.bridge.CertificatePrompt
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.ServerState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionReducerTest {
    private val server = ServerState(
        selfSession = 10u,
        channels = listOf(
            channel(0u, "Root"),
            channel(1u, "Lobby", parentId = 0u),
        ),
        people = listOf(person(10u, "Me", channelId = 0u)),
    )

    private fun fold(vararg events: BridgeEvent): SessionState =
        events.fold(SessionState()) { state, event -> state.fold(event) }

    private val connected = arrayOf(
        BridgeEvent.ConnectionChanged(ConnectionState.Connecting),
        BridgeEvent.ConnectionChanged(ConnectionState.Connected),
        BridgeEvent.ServerSynced(server),
    )

    private fun names(state: SessionState): List<String> {
        fun ChannelNode.names(): List<String> = listOf(channel.name) + people.map { it.name } + children.flatMap { it.names() }
        return state.server?.root?.names().orEmpty()
    }

    @Test
    fun aChannelPasswordQuestionIsAskedMarkedWrongAndEnds() {
        val asked = fold(*connected, BridgeEvent.ChannelPasswordChanged(1u, ChannelPasswordState.REQUIRED))
        assertEquals(ChannelPasswordPrompt(1u, wrong = false), asked.channelPassword)
        val wrong = asked.fold(BridgeEvent.ChannelPasswordChanged(1u, ChannelPasswordState.WRONG))
        assertEquals(ChannelPasswordPrompt(1u, wrong = true), wrong.channelPassword)
        assertNull(wrong.fold(BridgeEvent.ChannelPasswordChanged(1u, ChannelPasswordState.ENDED)).channelPassword)
    }

    @Test
    fun aRefusalIsKeptAndTheEndOfTheConnectionForgetsQuestionsRefusalsAndHints() {
        val state = fold(
            *connected,
            BridgeEvent.ChannelPasswordChanged(1u, ChannelPasswordState.REQUIRED),
            BridgeEvent.ActionDenied(1u, "Permission denied."),
        ).withHint(UnsupportedHint(1, "Jonas", UnsupportedKind.WatchTogether))
        assertEquals(DeniedAction(1u, "Permission denied."), state.denied)

        val ended = state.fold(BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null)))
        assertNull(ended.channelPassword)
        assertNull(ended.denied)
        assertEquals(emptyList<UnsupportedHint>(), ended.hints)
    }

    @Test
    fun hintsKeepOnlyTheNewestFew() {
        val state = (1L..5L).fold(SessionState()) { state, id ->
            state.withHint(UnsupportedHint(id, "Jonas", UnsupportedKind.WatchTogether))
        }
        assertEquals(listOf(3L, 4L, 5L), state.hints.map { it.id })
    }

    @Test
    fun aNewSessionIsIdleAndShowsNoServer() {
        val state = SessionState()
        assertEquals(ConnectionPhase.Idle, state.phase)
        assertFalse(state.isBusy)
        assertFalse(state.showsServer)
    }

    @Test
    fun connectingIsBusyButShowsNoServerYet() {
        val state = fold(BridgeEvent.ConnectionChanged(ConnectionState.Connecting))
        assertEquals(ConnectionPhase.Connecting, state.phase)
        assertTrue(state.isBusy)
        assertFalse(state.showsServer)
    }

    @Test
    fun anUnknownCertificateBecomesAPromptWithoutPreviousFingerprint() {
        val state = fold(
            BridgeEvent.ConnectionChanged(ConnectionState.Connecting),
            BridgeEvent.CertificatePromptRequired(CertificatePrompt("AA:BB", null)),
        )
        assertEquals(CertificatePromptState("AA:BB", null), state.certificatePrompt)
        assertFalse(checkNotNull(state.certificatePrompt).isChanged)
    }

    @Test
    fun aChangedCertificateKeepsThePreviousFingerprint() {
        val state = fold(BridgeEvent.CertificatePromptRequired(CertificatePrompt("CC:DD", "AA:BB")))
        assertEquals(CertificatePromptState("CC:DD", "AA:BB"), state.certificatePrompt)
        assertTrue(checkNotNull(state.certificatePrompt).isChanged)
    }

    @Test
    fun connectedClearsThePromptAndSyncShowsTheServer() {
        val state = fold(
            BridgeEvent.ConnectionChanged(ConnectionState.Connecting),
            BridgeEvent.CertificatePromptRequired(CertificatePrompt("AA:BB", null)),
            BridgeEvent.ConnectionChanged(ConnectionState.Connected),
            BridgeEvent.ServerSynced(server),
        )
        assertNull(state.certificatePrompt)
        assertTrue(state.showsServer)
        assertEquals(listOf("Root", "Me", "Lobby"), names(state))
    }

    @Test
    fun connectedWithoutSyncDoesNotShowTheServer() {
        val state = fold(BridgeEvent.ConnectionChanged(ConnectionState.Connected))
        assertTrue(state.isBusy)
        assertFalse(state.showsServer)
    }

    @Test
    fun channelsChangedAddsAndRenamesChannels() {
        val state = fold(
            *connected,
            BridgeEvent.ChannelsChanged(
                listOf(
                    channel(1u, "Lounge", parentId = 0u),
                    channel(2u, "Games", parentId = 0u),
                ),
            ),
        )
        assertEquals(listOf("Root", "Me", "Games", "Lounge"), names(state))
    }

    @Test
    fun channelRemovedDropsTheChannelAndItsSubChannels() {
        val state = fold(
            *connected,
            BridgeEvent.ChannelsChanged(listOf(channel(2u, "Sub", parentId = 1u))),
            BridgeEvent.ChannelRemoved(1u),
        )
        assertEquals(listOf("Root", "Me"), names(state))
    }

    @Test
    fun personChangedAddsAPersonAndMovesThemBetweenChannels() {
        val joined = fold(*connected, BridgeEvent.PersonChanged(person(11u, "Alice", channelId = 0u)))
        assertEquals(listOf("Root", "Alice", "Me", "Lobby"), names(joined))

        val moved = joined.fold(BridgeEvent.PersonChanged(person(11u, "Alice", channelId = 1u)))
        assertEquals(listOf("Root", "Me", "Lobby", "Alice"), names(moved))
    }

    @Test
    fun personRemovedDropsThePerson() {
        val state = fold(
            *connected,
            BridgeEvent.PersonChanged(person(11u, "Alice", channelId = 1u)),
            BridgeEvent.PersonRemoved(11u),
        )
        assertEquals(listOf("Root", "Me", "Lobby"), names(state))
    }

    @Test
    fun changesBeforeTheServerIsSyncedAreIgnored() {
        val state = fold(
            BridgeEvent.PersonChanged(person(11u, "Alice", channelId = 1u)),
            BridgeEvent.ChannelRemoved(1u),
        )
        assertNull(state.server)
    }

    @Test
    fun reconnectingKeepsTheLastKnownServerVisible() {
        val state = fold(*connected, BridgeEvent.ConnectionChanged(ConnectionState.Reconnecting(2u, 5u, 4u)))
        assertEquals(ConnectionPhase.Reconnecting(attempt = 2, maxAttempts = 5), state.phase)
        assertTrue(state.showsServer)
        assertTrue(state.isBusy)
    }

    @Test
    fun disconnectingOnRequestGoesBackToIdleAndForgetsTheServer() {
        val state = fold(*connected, BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null)))
        assertEquals(SessionState(), state)
    }

    @Test
    fun disconnectingWithAnErrorFailsAndForgetsServerAndPrompt() {
        val state = fold(
            *connected,
            BridgeEvent.CertificatePromptRequired(CertificatePrompt("AA:BB", null)),
            BridgeEvent.ConnectionChanged(
                ConnectionState.Disconnected(BridgeException.ServerUnreachable("refused")),
            ),
        )
        assertEquals(SessionState(phase = ConnectionPhase.Failed(ConnectionError.ServerUnreachable)), state)
        assertFalse(state.isBusy)
    }

    @Test
    fun theServerListSurvivesTheEndOfAConnection() {
        val servers = listOf(savedServer(1, "Nordlicht"), savedServer(2, "Tidepool"))
        val state = fold(
            BridgeEvent.ServersChanged(servers),
            *connected,
            BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null)),
        )
        assertEquals(SessionState(servers = servers, serversLoaded = true), state)
    }

    @Test
    fun theFailedServerIsRememberedForTheRetryAndForgottenAfterAPlainDisconnect() {
        val connecting = SessionState(phase = ConnectionPhase.Connecting, activeServerId = 2)

        val failed = connecting.fold(
            BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(BridgeException.NameInUse("taken"))),
        )
        assertEquals(2L, failed.activeServerId)
        assertEquals(ConnectionPhase.Failed(ConnectionError.NameInUse), failed.phase)

        val ended = connecting.fold(BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null)))
        assertNull(ended.activeServerId)
    }

    @Test
    fun everyEngineErrorMapsToItsOwnConnectionError() {
        val mapping = mapOf(
            BridgeException.NotConnected("d") to ConnectionError.NotConnected,
            BridgeException.ServerUnreachable("d") to ConnectionError.ServerUnreachable,
            BridgeException.WrongPassword("d") to ConnectionError.WrongPassword,
            BridgeException.NameInUse("d") to ConnectionError.NameInUse,
            BridgeException.CertificateRejected("d") to ConnectionError.CertificateRejected,
            BridgeException.CertificateChanged("d") to ConnectionError.CertificateChanged,
            BridgeException.ServerTooOld("d") to ConnectionError.ServerTooOld,
            BridgeException.Banned("d") to ConnectionError.Banned,
            BridgeException.NotFound("d") to ConnectionError.NotFound,
            BridgeException.PermissionDenied("d") to ConnectionError.PermissionDenied,
            BridgeException.InvalidInput("d") to ConnectionError.InvalidInput,
            BridgeException.SecureStorageUnavailable("d") to ConnectionError.SecureStorageUnavailable,
            BridgeException.Io("d") to ConnectionError.Io,
            BridgeException.DuplicateIdentity("d") to ConnectionError.DuplicateIdentity,
            BridgeException.LastIdentity("d") to ConnectionError.LastIdentity,
            BridgeException.NoIdentity("d") to ConnectionError.NoIdentity,
            BridgeException.Internal("d") to ConnectionError.Internal,
        )
        assertEquals(ConnectionError.entries.toSet(), mapping.values.toSet())
        mapping.forEach { (exception, error) -> assertEquals(error, exception.toConnectionError()) }
    }

    @Test
    fun aWhisperTheEngineEndedIsCounted() {
        val once = SessionState().fold(BridgeEvent.WhisperEnded)
        assertEquals(1, once.whispersEnded)
        assertEquals(2, once.fold(BridgeEvent.WhisperEnded).whispersEnded)
    }

    @Test
    fun theIdentitiesFollowTheEngineAndThePhoneSettingsAreKept() {
        val state = SessionState()
        assertNull("not known before they were read", state.identities)
        assertEquals(emptyList<Identity>(), state.fold(BridgeEvent.IdentitiesChanged(emptyList())).identities)
        assertEquals(listOf(FAKE_IDENTITY), state.fold(BridgeEvent.IdentitiesChanged(listOf(FAKE_IDENTITY))).identities)
        val settings = MobileSettings(
            talkModeChosen = true,
            defaultOutput = DefaultOutput.SPEAKER,
            mobileDataAutoplayStreams = false,
            mobileDataLoadMedia = true,
            mobileDataReducedVoice = false,
            idleDisconnect = false,
            notifySenderOnly = true,
            updateCheck = true,
        )
        assertEquals(state.copy(mobileSettings = settings), state.fold(BridgeEvent.MobileSettingsChanged(settings)))
    }

    private fun activity(id: Int, kind: ActivityKind = ActivityKind.JOINED) = BridgeEvent.ActivityAdded(
        ActivityEntry(
            id = id.toULong(),
            kind = kind,
            session = 20u,
            name = "Anna",
            isSelf = false,
            channelId = 1u,
            channelName = "Lobby",
            atMs = id.toLong(),
        ),
    )

    @Test
    fun theActivityLogIsKeptNewestFirstForTheConnectionOnly() {
        val state = fold(*connected, activity(1, ActivityKind.CONNECTED), activity(2), activity(3, ActivityKind.MOVED))
        assertEquals(listOf(3uL, 2uL, 1uL), state.activity.map { it.id })

        // As the bridge: a sync after a reconnect starts the log again, the end of a connection forgets it.
        assertEquals(emptyList<ActivityEntry>(), state.fold(BridgeEvent.ServerSynced(server)).activity)
        assertEquals(
            emptyList<ActivityEntry>(),
            state.fold(BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null))).activity,
        )
    }

    @Test
    fun theActivityLogKeepsAsManyEntriesAsTheBridge() {
        val state = (1..MAX_ACTIVITY + 5).fold(fold(*connected)) { state, id -> state.fold(activity(id)) }
        assertEquals(MAX_ACTIVITY, state.activity.size)
        assertEquals((MAX_ACTIVITY + 5).toULong(), state.activity.first().id)
        assertEquals(6uL, state.activity.last().id)
    }

    @Test
    fun theSharedSettingsFollowTheEngine() {
        val settings = AppSettings(
            language = null,
            linkPreviews = true,
            historyMaxAgeDays = 30u,
            notifyPrivateMessages = false,
            notifyMentions = true,
            directConnections = DirectConnections.ASK,
        )
        assertNull("not known before they were read", SessionState().appSettings)
        assertEquals(settings, SessionState().fold(BridgeEvent.AppSettingsChanged(settings)).appSettings)
    }

    @Test
    fun decidingDirectConnectionsInTheSettingsAnswersAWaitingQuestion() {
        val asked = SessionState().fold(BridgeEvent.DirectConnectionsQuestion)
        assertTrue(asked.directConnectionsQuestion)
        val undecided = asked.fold(BridgeEvent.AppSettingsChanged(FAKE_APP_SETTINGS))
        assertTrue("still undecided, still asked", undecided.directConnectionsQuestion)
        for (decision in listOf(DirectConnections.ALLOWED, DirectConnections.REFUSED)) {
            val decided = asked.fold(BridgeEvent.AppSettingsChanged(FAKE_APP_SETTINGS.copy(directConnections = decision)))
            assertFalse(decision.name, decided.directConnectionsQuestion)
        }
    }

    @Test
    fun aChangedContentFilterShowsThePeopleAndTheLogAsTheBridgeMasksThemNow() {
        val before = fold(*connected, BridgeEvent.PersonChanged(person(11u, "Zonk", channelId = 1u)), activity(1))
        assertNull("Not read yet", before.contentFilter)
        val on = ContentFilterSettings(enabled = true, ownWords = listOf("zonk"))
        val masked = activity(1).entry.copy(name = "A***")
        val after = before.fold(BridgeEvent.ContentFilterChanged(on, listOf(person(11u, "Z***", channelId = 1u)), listOf(masked)))

        assertEquals(on, after.contentFilter)
        assertEquals(before.contentFilterChanges + 1, after.contentFilterChanges)
        assertEquals("Z***", after.server!!.people[11u]!!.name)
        assertEquals("Others stay as they were", "Me", after.server!!.people[10u]!!.name)
        assertEquals(listOf(masked), after.activity)
    }

    @Test
    fun aContentFilterChangeWithoutAConnectionKeepsNoPeople() {
        val on = ContentFilterSettings(enabled = true, ownWords = emptyList())
        val state = SessionState().fold(BridgeEvent.ContentFilterChanged(on, emptyList(), emptyList()))
        assertNull(state.server)
        assertEquals(on, state.contentFilter)
        assertEquals(1, state.contentFilterChanges)
    }
}
