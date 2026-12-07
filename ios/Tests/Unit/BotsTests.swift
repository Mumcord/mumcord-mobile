// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// Bots are listed as on the desktop (FR-5.137, desktop issue #458).
final class BotsTests: XCTestCase {
    private let relay = person(30, "zz-relay", channelId: Mockup.lobby, bot: PersonBot(voice: false, modules: ["peer", "history"], software: "Mumbot 0.6.0"))
    private let music = person(31, "Abba", channelId: Mockup.gaming, bot: PersonBot(voice: true, modules: ["music"], software: "Mumbot"))
    private lazy var server: ServerState = {
        var server = mockupServer()
        server.people += [relay, music]
        return server
    }()
    private lazy var session = [
        BridgeEvent.connectionChanged(state: .connected),
        BridgeEvent.serverSynced(server: server),
    ].reduce(SessionState()) { state, event in state.fold(event) }

    private func state(_ local: ConnectedLocal = ConnectedLocal()) throws -> ConnectedUiState {
        try XCTUnwrap(connectedUiState(session: session, local: local, serverName: "Nordlicht"))
    }

    private func people(_ rows: [ChannelListRow]) -> [PersonItem] {
        rows.compactMap { row in
            if case .person(let item) = row { return item }
            return nil
        }
    }

    func testBotsThatNeverTalkComeFirstThenByName() {
        XCTAssertEqual(serverBots(server.people).map(\.name), ["zz-relay", "Abba"])
    }

    func testASilentBotIsOnlyInTheBotsSectionAndCountsNowhere() throws {
        let state = try state()
        let names = people(state.rows).map(\.name)
        XCTAssertFalse(names.contains("zz-relay"))
        XCTAssertTrue(names.contains("Abba"), "the music bot stays in its channel")
        XCTAssertEqual(state.peopleOnline, 6, "the five people and the music bot")
        let lobby = state.rows.compactMap { row -> ChannelItem? in
            if case .channel(let item) = row, item.id == Mockup.lobby { return item }
            return nil
        }
        XCTAssertEqual(lobby.first?.peopleCount, 3)
    }

    func testABotWithVoiceCarriesTheBotBadge() throws {
        let rows = try state().rows
        XCTAssertEqual(people(rows).first { $0.name == "Abba" }?.badge, .bot)
        XCTAssertEqual(people(rows).first { $0.name == "Anna" }?.badge, PersonBadge.none)
    }

    func testTheSectionIsFoldedAtFirstAndListsEveryBotWhenOpen() throws {
        XCTAssertEqual(try state().rows.last, .botsHeader(count: 2, expanded: false))
        var local = ConnectedLocal()
        local.botsOpen = true
        let open = try state(local).rows
        XCTAssertEqual(Array(open.suffix(3)), [
            .botsHeader(count: 2, expanded: true),
            .bot(BotItem(session: 30, name: "zz-relay", channelName: "Lobby", modules: ["peer", "history"], talking: false)),
            .bot(BotItem(session: 31, name: "Abba", channelName: "Gaming", modules: ["music"], talking: false)),
        ])
    }

    func testASearchShowsTheMatchingBotsUnfolded() throws {
        var local = ConnectedLocal()
        local.searching = true
        local.query = "relay"
        XCTAssertEqual(try state(local).rows, [
            .botsHeader(count: 1, expanded: nil),
            .bot(BotItem(session: 30, name: "zz-relay", channelName: "Lobby", modules: ["peer", "history"], talking: false)),
        ])
    }

    func testTheVoiceViewLeavesTheSilentBotOut() {
        var moved = relay
        moved.channelId = Mockup.gaming
        let tiles = voiceTileRows(people: server.people + [moved], channelId: Mockup.gaming).flatMap { $0 }
        XCTAssertNil(tiles.first { $0.name == "zz-relay" })
    }

    func testTheSheetOfABotShowsItsBadgeAndSoftware() throws {
        var local = ConnectedLocal()
        local.personSession = 30
        guard case .person(let sheet) = try state(local).sheet else { return XCTFail("no person sheet") }
        XCTAssertEqual(sheet.badge, .bot)
        XCTAssertEqual(sheet.bot?.software, "Mumbot 0.6.0")
    }

    func testTheModulesReadInTheDesktopsWording() {
        XCTAssertEqual(botLine(channelName: "Lobby", modules: ["peer", "history", "x-custom"]), "in Lobby · Relay · Chat history · x-custom")
    }
}
