// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// The update notice on the server list (FR-5.102, AC-5.39) and About Mumcord with its licences
/// (FR-5.100), as `AboutUiFlowTest` on Android: against the fake engine and a fake release source
/// (`update`: the app is release 0.2.0, the latest release 0.3.0). GitHub is never asked, and the
/// TestFlight page of these tests is on this machine, so opening it contacts nobody.
final class AboutFlowUITests: XCTestCase {
    private let testFlight = "https://localhost/mumcord-testflight"

    override func setUp() {
        continueAfterFailure = false
    }

    func testTheNoticeOpensTheTestFlightPageAndCanBeClosed() {
        let app = launchApp("servers,update", arguments: ["-mumcordTestFlight", testFlight])
        expectAppears(app.element("update-notice"))
        expectAppears(app.element(containing: "Version 0.3.0 is available."))

        tapWhenReady(app.element("update-testflight"))
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 30), "the TestFlight page opens in the browser")
        app.activate()

        tapWhenReady(app.element("update-dismiss"))
        expectGone(app.element("update-notice"))
    }

    func testWithoutATestFlightPageTheNoticeHasNoAction() {
        let app = launchApp("servers,update")
        expectAppears(app.element("update-notice"))
        expectAppears(app.element("update-dismiss"))
        XCTAssertFalse(app.element("update-testflight").exists)
    }

    func testWithTheCheckSwitchedOffNoNoticeAppears() {
        let app = launchApp("servers,update,update-off", arguments: ["-mumcordTestFlight", testFlight])
        expectAppears(app.element("Connect to Nordlicht"))
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.element("update-notice").exists)
    }

    func testAboutShowsTheVersionsAndLicencesAndTheSwitchIsSaved() {
        let app = launchApp("servers,update", arguments: ["-mumcordTestFlight", testFlight])
        expectAppears(app.element("update-notice"))
        tapWhenReady(app.element("server-settings"))
        let aboutRow = app.element("more-about")
        reveal(aboutRow, in: app)
        aboutRow.tapCenter()
        expectAppears(app.element("about"))
        expectAppears(app.element(containing: "Version 0.3.0 is available."))
        expectAppears(app.element("0.2.0"))

        let licences = app.element("about-licences")
        reveal(licences, in: app)
        licences.tapCenter()
        expectAppears(app.element("licences"))
        expectAppears(app.element(containing: "Instrument Sans"))
        tapWhenReady(app.element("Back to About"))
        expectAppears(app.element("about"))
        tapWhenReady(app.element("Back to More"))

        tapWhenReady(app.element("more-settings"))
        let toggle = app.switches.matching(identifier: "settings-update-check").firstMatch
        reveal(toggle, in: app)
        expectSwitch(app, on: true)
        toggle.tapCenter()
        expectSwitch(app, on: false)
        tapWhenReady(app.element("Back to More"))
        tapWhenReady(app.element("Back to the server list"))
        expectAppears(app.element("Connect to Nordlicht"))
        XCTAssertFalse(app.element("update-notice").exists, "the switch hides the notice")
    }

    private func expectSwitch(_ app: XCUIApplication, on: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let wanted = NSPredicate(format: "identifier == %@ AND value == %@", "settings-update-check", on ? "1" : "0")
        expectAppears(app.switches.matching(wanted).firstMatch, file: file, line: line)
    }
}
