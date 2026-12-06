// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine and made-up crash reports (`CrashMockup`) to the states
/// of the Android screenshots of the crash reports, and keeps a picture of each in both themes, as
/// `ios-crash-<name>-<theme>`. None of the screens has a mockup.
final class CrashScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        // The sheets slide in and the lists settle; the picture is taken once they are still.
        awaitStillScreen()
        keepScreenshot(of: app, named: "ios-crash-\(name)-\(theme)")
    }

    private func launch(_ options: String, theme: String) -> XCUIApplication {
        launchApp("servers," + options, theme: theme, locale: "en_US")
    }

    /// The crash list, reached through the server list's settings icon.
    private func openList(_ app: XCUIApplication) {
        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        expectAppears(app.element("crash-report-row"))
    }

    // MARK: States

    /// The notice on the server list after a crash in an earlier run.
    private func notice(theme: String) {
        let app = launch("crashes", theme: theme)
        expectAppears(app.element("crash-notice"))
        expectAppears(app.element(containing: "5 online · 24 ms"))
        capture(app, "notice", theme: theme)
    }

    /// "Send crash report?" with what is sent.
    private func upload(theme: String) {
        let app = launch("crashes", theme: theme)
        tapWhenReady(app.element("crash-notice-report"))
        expectAppears(app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "crash-upload-preview", "Mumcord crash report"))
            .firstMatch)
        capture(app, "upload", theme: theme)
    }

    /// The saved reports: the newest new one and an uploaded native crash.
    private func reports(theme: String) {
        let app = launch("crashes-seen", theme: theme)
        openList(app)
        capture(app, "reports", theme: theme)
    }

    /// "Delete crash report?"
    private func delete(theme: String) {
        let app = launch("crashes-seen", theme: theme)
        openList(app)
        tapWhenReady(app.descendants(matching: .any).matching(identifier: "crash-report-delete").element(boundBy: 0))
        expectAppears(app.element("crash-delete-confirm"))
        capture(app, "delete", theme: theme)
    }

    /// The list without a report.
    private func empty(theme: String) {
        let app = launch("plain", theme: theme)
        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        expectAppears(app.element(containing: "No crash reports"))
        capture(app, "empty", theme: theme)
    }

    // MARK: Tests

    func testNoticeDark() { notice(theme: "dark") }
    func testNoticeLight() { notice(theme: "light") }
    func testUploadDark() { upload(theme: "dark") }
    func testUploadLight() { upload(theme: "light") }
    func testReportsDark() { reports(theme: "dark") }
    func testReportsLight() { reports(theme: "light") }
    func testDeleteDark() { delete(theme: "dark") }
    func testDeleteLight() { delete(theme: "light") }
    func testEmptyDark() { empty(theme: "dark") }
    func testEmptyLight() { empty(theme: "light") }
}
