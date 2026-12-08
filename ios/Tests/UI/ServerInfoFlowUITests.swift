// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// The server info from the server menu at the top of the Channels tab and a person's connection
/// info from their sheet (FR-5.134, AC-5.54), against the fake engine on the server of mockup
/// `02-channels`.
final class ServerInfoFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func connect(_ options: String = "") -> XCUIApplication {
        let app = launchApp("servers" + options)
        tapWhenReady(app.element("Connect to Nordlicht"))
        return app
    }

    private func openServerInfo(_ app: XCUIApplication) {
        tapWhenReady(app.element("server-menu"))
        tapWhenReady(app.element("server-menu-info"))
        expectAppears(app.row("info-row", containing: "SHA-256"))
    }

    func testAServerWithARelayShowsTheMumpeerVersion() {
        let app = connect()
        openServerInfo(app)
        expectAppears(app.row("info-row", containing: "Version: 1.5.735"))
        reveal(app.row("info-row", containing: "Mumpeer version"), in: app)
        XCTAssertTrue(app.row("info-row", containing: "Mumpeer version: 0.9.2").exists)
    }

    func testAServerWithoutARelayHasNoMumpeerVersionRow() {
        let app = connect(",no-relay")
        openServerInfo(app)
        expectAppears(app.row("info-row", containing: "Mumpeer relay: No"))
        XCTAssertFalse(app.row("info-row", containing: "Mumpeer version").exists)
    }

    func testTheConnectionInfoShowsTheRecentWindowAndGoesBackToThePersonSheet() {
        let app = connect()
        tapWhenReady(app.row("person-row", containing: "Jonas"))
        expectAppears(app.element("person-sheet"))
        let entry = app.element("person-connection-info")
        reveal(entry, in: app)
        entry.tapCenter()
        expectAppears(app.row("info-row", containing: "Ping: 42 ms"))
        XCTAssertTrue(app.row("info-row", containing: "Packet loss (last 5 min)").exists)
        // A tap on the backdrop above the sheet goes back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        expectAppears(app.element("person-sheet"))
    }
}
