// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.PersonBot
import app.mumcord.mobile.session.MOCKUP_GAMING
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.fold
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.person
import app.mumcord.mobile.session.serverBots
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Bots are listed as on the desktop (FR-5.137, desktop issue #458). */
class BotsTest {
    private val relay = person(30u, "zz-relay", channelId = MOCKUP_LOBBY, bot = PersonBot(false, listOf("peer", "history"), "Mumbot 0.6.0"))
    private val music = person(31u, "Abba", channelId = MOCKUP_GAMING, bot = PersonBot(true, listOf("music"), "Mumbot"))
    private val server = mockupServer().let { it.copy(people = it.people + relay + music) }
    private val session = listOf(
        BridgeEvent.ConnectionChanged(ConnectionState.Connected),
        BridgeEvent.ServerSynced(server),
    ).fold(SessionState()) { state, event -> state.fold(event) }

    private fun state(local: ConnectedLocal = ConnectedLocal()) = connectedUiState(session, local, "Nordlicht")!!

    @Test
    fun botsThatNeverTalkComeFirstThenByName() {
        assertEquals(listOf("zz-relay", "Abba"), serverBots(server.people).map { it.name })
    }

    @Test
    fun aSilentBotIsOnlyInTheBotsSectionAndCountsNowhere() {
        val rows = state().rows
        val people = rows.filterIsInstance<ChannelListRow.PersonItem>().map { it.name }
        assertEquals(false, "zz-relay" in people)
        assertEquals("the music bot stays in its channel", true, "Abba" in people)
        val lobby = rows.filterIsInstance<ChannelListRow.ChannelItem>().first { it.id == MOCKUP_LOBBY }
        assertEquals(3, lobby.peopleCount)
        assertEquals("the five people and the music bot", 6, state().peopleOnline)
    }

    @Test
    fun aBotWithVoiceCarriesTheBotBadgeInItsChannel() {
        val abba = state().rows.filterIsInstance<ChannelListRow.PersonItem>().first { it.name == "Abba" }
        assertEquals(PersonBadge.Bot, abba.badge)
        val anna = state().rows.filterIsInstance<ChannelListRow.PersonItem>().first { it.name == "Anna" }
        assertEquals(PersonBadge.None, anna.badge)
    }

    @Test
    fun theSectionIsFoldedAtFirstAndListsEveryBotWithItsChannelWhenOpen() {
        val folded = state().rows
        assertEquals(ChannelListRow.BotsHeader(2, expanded = false), folded.last())
        val open = state(ConnectedLocal(botsOpen = true)).rows
        assertEquals(ChannelListRow.BotsHeader(2, expanded = true), open[open.size - 3])
        assertEquals(
            listOf(
                ChannelListRow.BotItem(30u, "zz-relay", "Lobby", listOf("peer", "history"), talking = false),
                ChannelListRow.BotItem(31u, "Abba", "Gaming", listOf("music"), talking = false),
            ),
            open.takeLast(2),
        )
    }

    @Test
    fun aSearchShowsTheMatchingBotsUnfolded() {
        val rows = state(ConnectedLocal(searching = true, query = "relay")).rows
        assertEquals(listOf(ChannelListRow.BotsHeader(1, expanded = null), ChannelListRow.BotItem(30u, "zz-relay", "Lobby", listOf("peer", "history"), false)), rows)
    }

    @Test
    fun theVoiceViewLeavesTheSilentBotOut() {
        val tiles = voiceTileRows(server.people + relay.copy(channelId = MOCKUP_GAMING), MOCKUP_GAMING).flatten()
        assertNull(tiles.firstOrNull { it.name == "zz-relay" })
    }

    @Test
    fun theSheetOfABotShowsItsBadgeAndWhatItIs() {
        val sheet = state(ConnectedLocal(personSession = 30u)).sheet as ConnectedSheet.PersonSheet
        assertEquals(PersonBadge.Bot, sheet.badge)
        assertEquals("Mumbot 0.6.0", sheet.bot?.software)
    }

    @Test
    fun theControllerRemembersTheSectionForTheNextConnection() {
        val store = InMemoryBotsSectionStore()
        store.open = true
        assertEquals(true, ConnectedLocal(botsOpen = store.open).botsOpen)
    }
}
