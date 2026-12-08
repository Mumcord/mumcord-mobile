// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine to the server menu, the server info and a person's
/// connection info (FR-5.134), as the Android screenshot tests, and keeps a picture of each in
/// both themes, as `ios-<name>-<theme>`.
final class ServerInfoScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        // The sheets slide in; the picture is taken once they are still.
        Thread.sleep(forTimeInterval: 0.5)
        keepScreenshot(of: app, named: "ios-\(name)-\(theme)")
    }

    private func connect(theme: String) -> XCUIApplication {
        let app = launchApp("servers", theme: theme, locale: "en_US")
        tapWhenReady(app.element("Connect to Nordlicht"))
        return app
    }

    private func serverMenu(theme: String) {
        let app = connect(theme: theme)
        tapWhenReady(app.element("server-menu"))
        expectAppears(app.element("server-menu-info"))
        capture(app, "server-menu", theme: theme)
    }

    private func serverInfo(theme: String) {
        let app = connect(theme: theme)
        tapWhenReady(app.element("server-menu"))
        tapWhenReady(app.element("server-menu-info"))
        expectAppears(app.row("info-row", containing: "SHA-256"))
        capture(app, "server-info", theme: theme)
    }

    private func connectionInfo(theme: String) {
        let app = connect(theme: theme)
        tapWhenReady(app.row("person-row", containing: "Jonas"))
        let entry = app.element("person-connection-info")
        reveal(entry, in: app)
        entry.tapCenter()
        expectAppears(app.row("info-row", containing: "Ping"))
        capture(app, "connection-info", theme: theme)
    }

    func testServerMenuDark() { serverMenu(theme: "dark") }
    func testServerMenuLight() { serverMenu(theme: "light") }
    func testServerInfoDark() { serverInfo(theme: "dark") }
    func testServerInfoLight() { serverInfo(theme: "light") }
    func testConnectionInfoDark() { connectionInfo(theme: "dark") }
    func testConnectionInfoLight() { connectionInfo(theme: "light") }
}
