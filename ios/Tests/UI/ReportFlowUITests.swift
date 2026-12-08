// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Reporting a person or a message (FR-5.142 … FR-5.144, AC-5.61) against the fake engine and a
/// stand-in for the report service, which answers with the number 7KQ2XD (`FakeReportSender`).
/// The user is Lea on the server of mockup `02-channels`.
final class ReportFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func connect(_ options: String) -> XCUIApplication {
        let app = launchApp("servers," + options)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.row("channel-row", containing: "Lobby"))
        return app
    }

    /// Holds the line of text of a message (the lower half of its row).
    private func hold(_ row: XCUIElement) {
        expectAppears(row)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 1.2)
    }

    private func tapRevealed(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        element.tapCenter()
    }

    /// Picks the reason, types a comment and opens the preview.
    private func fillForm(_ app: XCUIApplication, reason: String = "harassment", comment: String? = nil) {
        tapRevealed(app.element("report-reason-\(reason)"), in: app)
        XCTAssertTrue(app.element("report-reason-\(reason)").isSelected, "the chosen reason is read as selected")
        if let comment {
            reveal(app.input("Comment (optional)"), in: app)
            typeText(comment, into: app.input("Comment (optional)"))
            dismissKeyboard(in: app)
        }
        expectAppears(app.element(containing: "This server has no report contact. Your report goes to the Mumcord team"))
        tapRevealed(app.element("report-review"), in: app)
        expectAppears(app.element("report-preview"))
    }

    /// A row of the preview: the field's label and its value.
    private func previewRow(_ app: XCUIApplication, _ field: String, _ value: String) -> XCUIElement {
        app.row("report-preview-\(field)", containing: value)
    }

    func testAMessageReportFromTheChannelChatShowsWhatIsSentSendsItAndBlocks() {
        let app = connect("chat,report")
        tapWhenReady(app.element("Chat"))
        hold(app.row("chat-message", containing: "Evening all! Ready for tonight's session?"))
        tapWhenReady(app.element("message-action-report"))
        expectAppears(app.element("Report message"))
        // Nothing to review before a reason is chosen.
        XCTAssertFalse(app.element("report-review").isEnabled)
        fillForm(app, comment: "Spams the channel")

        for (field, value) in [
            ("reason", "Harassment"),
            ("comment", "Spams the channel"),
            ("email", "Not sent"),
            ("server", "nordlicht.example:64738"),
            ("server-name", "Nordlicht"),
            ("channel", "Lobby"),
            ("person", "Anna"),
            ("registered", "Yes"),
            ("message", "Evening all! Ready for tonight's session?"),
            ("chat", "Channel chat"),
            ("truncated", "No"),
            ("app", "mumcord-mobile"),
            ("platform", "ios"),
        ] {
            let row = previewRow(app, field, value)
            reveal(row, in: app)
            XCTAssertTrue(row.exists, "\(field): \(value)")
        }
        // Only the preview's rows: the chat below the sheet shows Lea's own messages.
        let reporter = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'report-preview-' AND label CONTAINS 'Lea'"))
            .firstMatch
        XCTAssertFalse(reporter.exists, "nothing about the reporter")

        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element(containing: "Report sent · number 7KQ2XD"))
        expectAppears(app.element("Anna is blocked for you"))
        tapWhenReady(app.element("report-undo-block"))
        expectAppears(app.element("Anna is no longer blocked"))
        XCTAssertFalse(app.element("report-undo-block").exists)
        tapWhenReady(app.element("report-done"))
        expectGone(app.element("report-done"))
    }

    func testAPersonReportFromALongPressInTheChannelListSendsNoMessage() {
        let app = connect("report")
        let ben = app.row("person-row", containing: "Ben")
        expectAppears(ben)
        ben.press(forDuration: 1.2)
        expectAppears(app.element("person-sheet"))
        tapRevealed(app.element("person-report"), in: app)
        expectAppears(app.element("Report Ben"))
        fillForm(app, reason: "spam")
        XCTAssertTrue(previewRow(app, "person", "Ben").exists)
        XCTAssertTrue(previewRow(app, "cert-hash", String(repeating: "02", count: 20)).exists)
        XCTAssertFalse(app.element("report-preview-message").exists, "a person report has no message")
        // "Back" keeps what was chosen.
        tapRevealed(app.element("report-back"), in: app)
        expectAppears(app.element("report-reason-spam"))
        XCTAssertTrue(app.element("report-reason-spam").isSelected)
        tapRevealed(app.element("report-review"), in: app)
        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element("Ben is blocked for you"))
        tapWhenReady(app.element("report-done"))
        // The block is the existing one: the person sheet now offers "Unblock".
        tapWhenReady(app.row("person-row", containing: "Ben"))
        reveal(app.row("person-block", containing: "Unblock"), in: app)
        XCTAssertTrue(app.row("person-block", containing: "Unblock").exists)
    }

    func testAPrivateMessageCanBeReported() {
        let app = connect("messages,report")
        tapWhenReady(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Messages")).firstMatch)
        tapWhenReady(app.row("conversation-row", containing: "Ben"))
        hold(app.row("chat-message", containing: "Thanks, got the map!"))
        tapWhenReady(app.element("message-action-report"))
        fillForm(app, reason: "other")
        let chat = previewRow(app, "chat", "Private chat")
        reveal(chat, in: app)
        XCTAssertTrue(chat.exists)
    }

    func testAVoiceTileOpensThePersonSheetWithReport() {
        let app = connect("voice-server,report")
        openVoiceViewThroughTheBar(in: app)
        let ben = app.row("voice-tile", containing: "Ben")
        expectAppears(ben)
        ben.press(forDuration: 1.2)
        expectAppears(app.element("person-sheet"))
        reveal(app.element("person-report"), in: app)
        XCTAssertTrue(app.element("person-report").exists)
    }

    func testTooManyReportsSaySo() {
        let app = connect("report,report-limited")
        tapWhenReady(app.row("person-row", containing: "Ben"))
        tapRevealed(app.element("person-report"), in: app)
        fillForm(app, reason: "spam")
        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element("Too many reports, try again later"))
        XCTAssertFalse(app.element(containing: "is blocked for you").exists)
    }

    func testAReportThatWasNotSentIsSentOnTryAgain() {
        let app = connect("report,report-offline")
        tapWhenReady(app.row("person-row", containing: "Ben"))
        tapRevealed(app.element("person-report"), in: app)
        fillForm(app, reason: "spam")
        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element("Your report was not sent. Check your connection and try again."))
        XCTAssertEqual(app.element("report-send").label, "Try again")
        tapRevealed(app.element("report-send"), in: app)
        expectAppears(app.element(containing: "Report sent · number 7KQ2XD"))
    }

    func testAnInvalidEmailIsNamed() {
        let app = connect("report")
        tapWhenReady(app.row("person-row", containing: "Ben"))
        tapRevealed(app.element("person-report"), in: app)
        tapRevealed(app.element("report-reason-spam"), in: app)
        reveal(app.input("Email (optional)"), in: app)
        // Return closes the keyboard: XCTest reads the report sheet as an alert, so a tap on the
        // keyboard's Done key runs the interruption handler, which taps the sheet's Cancel.
        typeText("me@example\n", into: app.input("Email (optional)"))
        tapRevealed(app.element("report-review"), in: app)
        expectAppears(app.element(containing: "Enter an email address such as name@example.org."))
        XCTAssertFalse(app.element("report-preview").exists)
    }

    func testOwnMessagesAndTheOwnEntryOfferNoReport() {
        let app = connect("chat,report")
        tapWhenReady(app.element("Chat"))
        hold(app.row("chat-message", containing: "Sure, give me five minutes."))
        expectAppears(app.element("message-action-reply"))
        XCTAssertFalse(app.element("message-action-report").exists)
    }

    func testWithoutTheReportServiceNothingIsOffered() {
        let app = connect("plain")
        tapWhenReady(app.row("person-row", containing: "Ben"))
        expectAppears(app.element("person-block"))
        XCTAssertFalse(app.element("person-report").exists)
    }

    func testAboutSaysHowToReportAbuse() {
        let app = launchApp("servers")
        tapWhenReady(app.element("server-settings"))
        let aboutRow = app.element("more-about")
        reveal(aboutRow, in: app)
        aboutRow.tapCenter()
        expectAppears(app.element("about"))
        let row = app.row("about-report-abuse", containing: "Hold a person or a message and choose Report")
        reveal(row, in: app)
        XCTAssertTrue(row.exists)
    }
}
