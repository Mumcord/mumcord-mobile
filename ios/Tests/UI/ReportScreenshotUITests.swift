// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine and the stand-in report service to the steps of a
/// report (FR-5.143, FR-5.144; no mockup), an error among them, and keeps a picture of each in
/// both themes, as `ios-report-<name>-<theme>`.
final class ReportScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        // The sheets slide in and the keyboard slides out; the picture is taken once they are still.
        Thread.sleep(forTimeInterval: 0.5)
        keepScreenshot(of: app, named: "ios-report-\(name)-\(theme)")
    }

    private func tapRevealed(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        element.tapCenter()
    }

    /// The report of Anna's first message in the Lobby chat, with a reason chosen.
    private func openMessageReport(theme: String) -> XCUIApplication {
        let app = launchApp("servers,chat,report", theme: theme, locale: "en_US")
        tapWhenReady(app.element("Connect to Nordlicht"))
        tapWhenReady(app.element("Chat"))
        let message = app.row("chat-message", containing: "Evening all! Ready for tonight's session?")
        expectAppears(message)
        message.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 1.2)
        expectAppears(app.element("message-action-report"))
        return app
    }

    private func messageActions(theme: String) {
        let app = openMessageReport(theme: theme)
        capture(app, "message-actions", theme: theme)
    }

    private func form(theme: String) {
        let app = openMessageReport(theme: theme)
        tapWhenReady(app.element("message-action-report"))
        tapRevealed(app.element("report-reason-harassment"), in: app)
        capture(app, "form", theme: theme)
    }

    private func preview(theme: String) {
        let app = openMessageReport(theme: theme)
        tapWhenReady(app.element("message-action-report"))
        tapRevealed(app.element("report-reason-harassment"), in: app)
        tapRevealed(app.element("report-review"), in: app)
        expectAppears(app.element("report-preview"))
        capture(app, "preview", theme: theme)
    }

    private func sent(theme: String) {
        let app = openMessageReport(theme: theme)
        tapWhenReady(app.element("message-action-report"))
        tapRevealed(app.element("report-reason-harassment"), in: app)
        tapRevealed(app.element("report-review"), in: app)
        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element("Anna is blocked for you"))
        capture(app, "sent", theme: theme)
    }

    /// The preview after a report could not be sent, with "Try again".
    private func notSent(theme: String) {
        let app = launchApp("servers,chat,report,report-offline", theme: theme, locale: "en_US")
        tapWhenReady(app.element("Connect to Nordlicht"))
        tapWhenReady(app.row("person-row", containing: "Ben"))
        tapRevealed(app.element("person-report"), in: app)
        tapRevealed(app.element("report-reason-spam"), in: app)
        tapRevealed(app.element("report-review"), in: app)
        tapRevealed(app.element("report-send"), in: app)
        let error = app.element("report-error")
        expectAppears(error)
        reveal(error, in: app)
        capture(app, "not-sent", theme: theme)
    }

    private func personSheet(theme: String) {
        let app = launchApp("servers,report", theme: theme, locale: "en_US")
        tapWhenReady(app.element("Connect to Nordlicht"))
        tapWhenReady(app.row("person-row", containing: "Ben"))
        reveal(app.element("person-report"), in: app)
        capture(app, "person-sheet", theme: theme)
    }

    func testMessageActionsDark() { messageActions(theme: "dark") }
    func testMessageActionsLight() { messageActions(theme: "light") }
    func testFormDark() { form(theme: "dark") }
    func testFormLight() { form(theme: "light") }
    func testPreviewDark() { preview(theme: "dark") }
    func testPreviewLight() { preview(theme: "light") }
    func testSentDark() { sent(theme: "dark") }
    func testSentLight() { sent(theme: "light") }
    func testNotSentDark() { notSent(theme: "dark") }
    func testNotSentLight() { notSent(theme: "light") }
    func testPersonSheetDark() { personSheet(theme: "dark") }
    func testPersonSheetLight() { personSheet(theme: "light") }
}
