// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// The Mumcord badge (FR-5.138) and the "Bot" badge that takes its place (FR-5.137).
final class PersonBadgeTests: XCTestCase {
    func testPeopleWhoUseMumcordCarryTheBadgeAndOthersNone() {
        XCTAssertEqual(person(1, "Maya", usesMumcord: true).badge, .mumcord)
        XCTAssertEqual(person(2, "Mumble user").badge, PersonBadge.none)
    }

    func testABotCarriesTheBotBadgeInsteadOfTheMumcordBadge() {
        let bot = person(3, "Mumbot", bot: PersonBot(voice: true, modules: ["music"], software: "Mumbot"), usesMumcord: true)
        XCTAssertEqual(bot.badge, .bot)
    }

    func testTheOwnTileCarriesTheBadgeToo() {
        let me = person(4, "Lea", channelId: Mockup.lobby, isSelf: true, usesMumcord: true)
        let other = person(5, "Ben", channelId: Mockup.lobby)
        let tiles = voiceTileRows(people: [me, other], channelId: Mockup.lobby).flatMap { $0 }
        XCTAssertEqual(tiles.first { $0.isSelf }?.badge, .mumcord)
        XCTAssertEqual(tiles.first { !$0.isSelf }?.badge, PersonBadge.none)
    }

    func testTheBadgeIsReadAsUsesMumcord() {
        XCTAssertEqual(PersonBadge.mumcord.nameBadge?.label, "Uses Mumcord")
    }
}
