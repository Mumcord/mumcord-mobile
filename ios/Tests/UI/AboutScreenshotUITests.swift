// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine and a fake release source to the states of the Android
/// screenshots of About Mumcord and the update notice, and keeps a picture of each in both themes,
/// as `ios-about-<name>-<theme>`. None of the screens has a mockup.
final class AboutScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        awaitStillScreen()
        keepScreenshot(of: app, named: "ios-about-\(name)-\(theme)")
    }

    /// Release 0.2.0 while 0.3.0 is out, with a TestFlight page configured.
    private func launch(theme: String) -> XCUIApplication {
        launchApp(
            "servers,update",
            theme: theme,
            locale: "en_US",
            arguments: ["-mumcordTestFlight", "https://localhost/mumcord-testflight"]
        )
    }

    private func openAbout(_ app: XCUIApplication) {
        tapWhenReady(app.element("server-settings"))
        let row = app.element("more-about")
        reveal(row, in: app)
        row.tapCenter()
        expectAppears(app.element("about"))
    }

    // MARK: States

    /// "Version 0.3.0 is available." on the server list.
    private func notice(theme: String) {
        let app = launch(theme: theme)
        expectAppears(app.element("update-notice"))
        expectAppears(app.element(containing: "5 online · 24 ms"))
        capture(app, "update-notice", theme: theme)
    }

    /// About Mumcord with the notice at the top.
    private func about(theme: String) {
        let app = launch(theme: theme)
        expectAppears(app.element("update-notice"))
        openAbout(app)
        expectAppears(app.element(containing: "Version 0.3.0 is available."))
        capture(app, "about", theme: theme)
    }

    /// The third-party licences.
    private func licences(theme: String) {
        let app = launch(theme: theme)
        openAbout(app)
        let row = app.element("about-licences")
        reveal(row, in: app)
        row.tapCenter()
        expectAppears(app.element(containing: "Instrument Sans"))
        capture(app, "licences", theme: theme)
    }

    func testUpdateNoticeDark() { notice(theme: "dark") }
    func testUpdateNoticeLight() { notice(theme: "light") }
    func testAboutDark() { about(theme: "dark") }
    func testAboutLight() { about(theme: "light") }
    func testLicencesDark() { licences(theme: "dark") }
    func testLicencesLight() { licences(theme: "light") }
}
