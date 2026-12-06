// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Crash reports (FR-5.103), as `CrashUiFlowTest` on Android: the notice on the server list, the
/// upload sheet that shows what is sent, and the list of saved reports. Against the fake engine
/// and made-up reports (`CrashMockup`), which record what would be sent; nothing goes to the crash
/// server. The last tests end the app on purpose and look at the report the next start shows.
final class CrashFlowUITests: XCTestCase {
    /// Set once a test ends the app on purpose: XCTest reports every crash of the app as a
    /// failure, also later in the test, and that one is the point of the test.
    private var crashExpected = false

    override func setUp() {
        continueAfterFailure = false
    }

    override func record(_ issue: XCTIssue) {
        if crashExpected && issue.compactDescription.contains("app.mumcord.mobile crashed") { return }
        super.record(issue)
    }

    func testTheNoticeLeadsToTheTextThatIsSentAndSendsItOnlyOnSend() {
        let app = launchApp("servers,crashes")
        expectAppears(app.element("crash-notice"))
        expectAppears(app.element(containing: "Mumcord closed unexpectedly."))

        tapWhenReady(app.element("crash-notice-report"))
        let preview = app.element("crash-upload-preview")
        expectAppears(preview)
        XCTAssertTrue((preview.value as? String ?? "").contains("attempt to subtract with overflow"))
        typeText("I was talking", into: app.element("What were you doing? (optional)"))
        expectAppears(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "crash-upload-preview", "comment:\nI was talking")).firstMatch)
        // Return starts a new line in the comment, so the keyboard stays: the sheet is scrolled
        // by the comment field instead, never across the keys, until Send is above them.
        let send = app.element("crash-upload-send")
        let comment = app.element("crash-upload-comment")
        var swipes = 0
        while !send.isHittable && swipes < 6 {
            comment.swipeUp()
            swipes += 1
        }
        send.tap()
        expectAppears(app.element(containing: "Report sent. Thank you!"))
        tapWhenReady(app.element("crash-notice-dismiss"))
        expectGone(app.element("crash-notice"))

        // The list marks the report as sent.
        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        expectAppears(app.row("crash-report-row", containing: "App error · v0.8.0 · Uploaded"))
    }

    func testCancelAndDismissSendNothing() {
        let app = launchApp("servers,crashes")
        tapWhenReady(app.element("crash-notice-report"))
        let cancel = app.element("crash-upload-cancel")
        reveal(cancel, in: app)
        cancel.tapCenter()
        expectGone(cancel)
        tapWhenReady(app.element("crash-notice-dismiss"))
        expectGone(app.element("crash-notice"))

        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        expectAppears(app.row("crash-report-row", containing: "App error · v0.8.0"))
        XCTAssertFalse(app.row("crash-report-row", containing: "App error · v0.8.0 · Uploaded").exists, "nothing was sent")
    }

    func testAFailedUploadKeepsTheSheetOpen() {
        let app = launchApp("servers,crashes,crash-upload-fails")
        tapWhenReady(app.element("crash-notice-report"))
        let send = app.element("crash-upload-send")
        reveal(send, in: app)
        send.tapCenter()
        expectAppears(app.element(containing: "The report could not be sent."))
        expectAppears(app.element("crash-upload-cancel"))
        expectAppears(app.element("crash-notice"))
    }

    func testOnlyNewCrashesBringTheNotice() {
        let app = launchApp("servers,crashes-seen")
        expectAppears(app.element("Connect to Nordlicht"))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.element("crash-notice").exists)
    }

    func testSavedReportsAreListedOnTheMoreTabAndDeleted() {
        let app = launchApp("servers,voice-server,crashes-seen")
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.row("person-row", containing: "Jonas"))
        tapWhenReady(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "More")).firstMatch)
        let row = app.element("more-crash-reports")
        reveal(row, in: app)
        row.tapCenter()
        expectAppears(app.element("crash-reports"))
        // The system ending the app is not listed: two of the three reports.
        expectAppears(app.row("crash-report-row", containing: "App error"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "crash-report-row").count, 2)
        expectAppears(app.element(containing: "Mumcord was stopped by SIGSEGV"))

        // The newest shown report comes first.
        tapWhenReady(app.descendants(matching: .any).matching(identifier: "crash-report-delete").element(boundBy: 0))
        tapWhenReady(app.element("crash-delete-confirm"))
        expectAppears(app.element(containing: "Report deleted."))
        expectGone(app.row("crash-report-row", containing: "App error"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "crash-report-row").count, 1)

        let deleteAll = app.element("crash-delete-all")
        reveal(deleteAll, in: app)
        deleteAll.tapCenter()
        expectAppears(app.element(containing: "1 report will be removed from this phone."))
        tapWhenReady(app.element("crash-delete-confirm"))
        expectAppears(app.element(containing: "No crash reports"))
        tapWhenReady(app.element("Back to More"))
        expectAppears(app.element("more-disconnect"))
    }

    // MARK: Real crashes (AC-5.40 as far as the simulator goes)

    /// Starts the app on the crash reports the engine saved on this simulator; `crash` ends it a
    /// second after the start.
    private func launchWithRealCrashes(crash: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-mumcordFakeEngine", "servers,crashes-real", "-mumcordSetupDone", "YES", "-mumcordTheme", "dark"]
            + languageArguments()
        if let crash { arguments += ["-mumcordCrash", crash] }
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 120), "the app did not come on screen")
        return app
    }

    /// Deletes every saved report, so each test sees only the crash it caused.
    private func deleteSavedReports() {
        let app = launchWithRealCrashes()
        expectAppears(app.element("Connect to Nordlicht"))
        if app.element("crash-notice-dismiss").waitForExistence(timeout: 2) {
            app.element("crash-notice-dismiss").tapCenter()
        }
        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        let deleteAll = app.element("crash-delete-all")
        if deleteAll.waitForExistence(timeout: 3) {
            reveal(deleteAll, in: app)
            deleteAll.tapCenter()
            tapWhenReady(app.element("crash-delete-confirm"))
            expectAppears(app.element(containing: "No crash reports"))
        }
        app.terminate()
    }

    /// Ends the app with the debug action and opens the report the next start offers.
    private func crashAndOpenReport(_ kind: String) -> (XCUIApplication, String) {
        deleteSavedReports()
        crashExpected = true
        let crashing = launchWithRealCrashes(crash: kind)
        XCTAssertTrue(crashing.wait(for: .notRunning, timeout: 20), "the debug action did not end the app")

        let app = launchWithRealCrashes()
        expectAppears(app.element("crash-notice"))
        tapWhenReady(app.element("crash-notice-report"))
        let preview = app.element("crash-upload-preview")
        expectAppears(preview)
        let deadline = Date().addingTimeInterval(10)
        var text = ""
        while Date() < deadline {
            text = preview.value as? String ?? ""
            if !text.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return (app, text)
    }

    func testASwiftRuntimeFailureIsSavedWithoutItsMessage() {
        let (app, report) = crashAndOpenReport("swift")
        XCTAssertTrue(report.contains("kind: foreign"), report)
        XCTAssertTrue(report.contains("cause: Swift runtime failure (SIGTRAP)"), report)
        XCTAssertTrue(report.contains("   Mumcord"), "the frames name the app's code: \(report)")
        XCTAssertFalse(report.contains("Lea"), "no names: \(report)")
        XCTAssertFalse(report.contains("10.0.0.7"), "no addresses: \(report)")
        XCTAssertFalse(report.contains("/Users/"), "no folders: \(report)")
        tapWhenReady(app.element("crash-upload-cancel"))
    }

    func testAnUncaughtExceptionIsSavedOnceWithoutItsMessage() {
        let (app, report) = crashAndOpenReport("exception")
        XCTAssertTrue(report.contains("kind: foreign"), report)
        XCTAssertTrue(report.contains("cause: NSInvalidArgumentException\n"), report)
        XCTAssertFalse(report.contains("Lea"), "no names: \(report)")
        XCTAssertFalse(report.contains("10.0.0.7"), "no addresses: \(report)")
        tapWhenReady(app.element("crash-upload-cancel"))
        tapWhenReady(app.element("crash-notice-dismiss"))
        tapWhenReady(app.element("server-settings"))
        tapWhenReady(app.element("more-crash-reports"))
        expectAppears(app.element("crash-report-row"))
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: "crash-report-row").count, 1,
            "the abort that follows the exception is not saved a second time"
        )
    }
}
