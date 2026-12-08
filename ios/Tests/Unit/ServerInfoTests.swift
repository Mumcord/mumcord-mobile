// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// Which rows the server info and the connection info show (FR-5.134, AC-5.54), and how the
/// model opens them against the fake engine.
@MainActor
final class ServerInfoTests: XCTestCase {
    private let box = EngineBox()

    private var engine: FakeEngine { box.engine }

    private func connected() async -> AppModel {
        let store = makeStore(box, server: mockupServer(), servers: [savedServer(1, "Nordlicht")])
        let model = AppModel(store: store, setupStore: InMemorySetupStore(firstStartDone: true))
        await assertEventually { model.uiState.session.serversLoaded }
        model.connect(1)
        await assertEventually { model.uiState.connected != nil }
        return model
    }

    private func sheet(_ model: AppModel) -> ConnectedSheet? {
        model.uiState.connected?.sheet
    }

    // MARK: Rows

    func testAServerWithoutARelayHasNoMumpeerVersionRow() {
        let sections = serverInfoSections(serverName: "Nordlicht", info: mockupServerInfo(relay: noRelay))
        XCTAssertEqual(sections.server, [
            .name("Nordlicht"),
            .address("voice.nordlicht.example:64738"),
            .version("1.5.735"),
            .operatingSystem("Linux"),
            .mumbot(bots: []),
            .relay(state: .none, host: nil),
        ])
        XCTAssertEqual(sections.certificate, [
            .certificateStatus(trusted: true),
            .certificateIssuer("R11"),
            .certificateValid(from: "2026-10-01", until: "2026-12-30"),
            .certificateFingerprint(mockupServerInfo().certificate.fingerprint),
        ])
    }

    func testAnAvailableRelayShowsItsVersionMumbotAndWhatItAllows() {
        let sections = serverInfoSections(serverName: "Nordlicht", info: mockupServerInfo(relay: availableRelay))
        XCTAssertEqual(Array(sections.server.dropFirst(4)), [
            .mumbot(bots: ["relaybot"]),
            .mumbotVersion("0.6.0"),
            .relay(state: .available, host: "relay.nordlicht.example"),
            .mumpeerVersion("0.9.2"),
            .relayAllows([.images, .files, .screenSharing]),
        ])
    }

    func testARelayThatReportsNoVersionKeepsItsRowEmpty() {
        var relay = noRelay
        relay.state = .relayDown
        relay.host = "relay.nordlicht.example"
        let sections = serverInfoSections(serverName: "Nordlicht", info: mockupServerInfo(relay: relay))
        XCTAssertEqual(Array(sections.server.dropFirst(4)), [
            .mumbot(bots: []),
            .relay(state: .relayDown, host: "relay.nordlicht.example"),
            .mumpeerVersion(nil),
        ])
    }

    func testAnOlderServerShowsOnlyTheFiguresSinceConnecting() {
        XCTAssertEqual(connectionRows(mockupConnection(session: 7)), [
            .ping(ms: 42),
            .loss(permille: 13),
            .late(permille: 5),
            .bandwidth(kbps: 72),
            .transport(.udp),
            .client("Mumble 1.5.735"),
            .operatingSystem("Android 16"),
        ])
    }

    func testAMumble16ServerAddsTheRecentWindowNextToTheFiguresSinceConnecting() {
        let recent = RecentPackets(windowSecs: 300, lossPermille: 30, latePermille: 2)
        XCTAssertEqual(Array(connectionRows(mockupConnection(session: 7, recent: recent)).prefix(5)), [
            .ping(ms: 42),
            .loss(permille: 13),
            .recentLoss(windowSecs: 300, permille: 30),
            .late(permille: 5),
            .recentLate(windowSecs: 300, permille: 2),
        ])
    }

    // MARK: Model

    func testTheServerMenuOpensTheServerInfoWhichIsReadAsItOpens() async {
        let model = await connected()
        model.openServerMenu()
        XCTAssertEqual(sheet(model), .serverMenu(serverName: "Nordlicht"))
        XCTAssertEqual(engine.serverInfoPart.reads, 0)

        model.openServerInfo()
        let expected = serverInfoSections(serverName: "Nordlicht", info: mockupServerInfo())
        await assertEventually { self.sheet(model) == .serverInfo(sections: expected) }
        XCTAssertEqual(engine.serverInfoPart.reads, 1)

        model.dismissSheet()
        XCTAssertNil(sheet(model))
    }

    func testAnOpenServerInfoIsReadAgainWhenTheRelayChanges() async {
        let model = await connected()
        engine.serverInfoPart.answer = mockupServerInfo(relay: noRelay)
        model.openServerMenu()
        model.openServerInfo()
        await assertEventually { self.engine.serverInfoPart.reads == 1 }
        engine.serverInfoPart.answer = mockupServerInfo(relay: availableRelay)
        engine.emit(.serverInfoChanged)
        let expected = serverInfoSections(serverName: "Nordlicht", info: mockupServerInfo(relay: availableRelay))
        await assertEventually { self.sheet(model) == .serverInfo(sections: expected) }
        XCTAssertEqual(engine.serverInfoPart.reads, 2)
    }

    func testAFailedReadClosesTheServerInfoAndSaysSo() async {
        let model = await connected()
        engine.serverInfoPart.failure = .NotConnected(detail: "gone")
        model.openServerMenu()
        model.openServerInfo()
        await assertEventually { self.sheet(model) == nil }
        await assertEventually { model.uiState.connected?.denied != nil }
    }

    func testTheConnectionInfoWatchesThePersonWhileItIsOpen() async {
        let model = await connected()
        model.openPerson(Mockup.jonas)
        model.openConnectionInfo()
        let recent = engine.serverInfoPart.recent
        let rows = connectionRows(mockupConnection(session: Mockup.jonas, recent: recent))
        await assertEventually { self.sheet(model) == .connectionInfo(name: "Jonas", rows: rows) }
        XCTAssertEqual(engine.serverInfoPart.watches, [Mockup.jonas])

        // Back goes to the person sheet, and the server is no longer asked.
        model.dismissSheet()
        guard case .person = sheet(model) else { return XCTFail("not back on the person sheet") }
        await assertEventually { self.engine.serverInfoPart.watches == [Mockup.jonas, nil] }

        // Another tab ends it too.
        model.openConnectionInfo()
        model.showTab(.messages)
        XCTAssertNil(sheet(model))
        await assertEventually { self.engine.serverInfoPart.watches == [Mockup.jonas, nil, Mockup.jonas, nil] }
    }
}
