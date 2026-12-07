// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.PersonBot
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.buildChannelTree
import app.mumcord.mobile.session.channel
import app.mumcord.mobile.session.person
import org.junit.Assert.assertEquals
import org.junit.Test

/** The Mumcord badge (FR-5.138) and the "Bot" badge that takes its place (FR-5.137). */
class PersonBadgeTest {
    @Test
    fun peopleWhoUseMumcordCarryTheBadgeAndOthersNone() {
        assertEquals(PersonBadge.Mumcord, person(1u, "Maya", usesMumcord = true).badge())
        assertEquals(PersonBadge.None, person(2u, "Mumble user").badge())
    }

    @Test
    fun aBotCarriesTheBotBadgeInsteadOfTheMumcordBadge() {
        val bot = person(3u, "Mumbot", bot = PersonBot(true, listOf("music"), "Mumbot"), usesMumcord = true)
        assertEquals(PersonBadge.Bot, bot.badge())
    }

    @Test
    fun theOwnRowAndTileCarryTheBadgeToo() {
        val me = person(4u, "Lea", channelId = MOCKUP_LOBBY, isSelf = true, usesMumcord = true)
        val other = person(5u, "Ben", channelId = MOCKUP_LOBBY)
        val tiles = voiceTileRows(listOf(me, other), MOCKUP_LOBBY).flatten()
        assertEquals(PersonBadge.Mumcord, tiles.single { it.isSelf }.badge)
        assertEquals(PersonBadge.None, tiles.single { !it.isSelf }.badge)
        val tree = channelRows(
            buildChannelTree(listOf(channel(MOCKUP_LOBBY, "Lobby")), listOf(me, other)),
            MOCKUP_LOBBY,
            emptySet(),
        )
        assertEquals(PersonBadge.Mumcord, tree.filterIsInstance<ChannelListRow.PersonItem>().single { it.isSelf }.badge)
    }
}
