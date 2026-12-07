// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest
@testable import Mumcord

/// Which crash reports are shown, the notice, the upload sheet and deleting (FR-5.103), against
/// a fake source, as `CrashControllerTest` on Android. Nothing is sent anywhere.
@MainActor
final class CrashControllerTests: XCTestCase {
    private let panic = crashReport("crash-3.txt", createdMs: 3_000)
    private let native = crashReport("crash-2.txt", createdMs: 2_000, kind: .signal(name: "SIGSEGV"))
    private let foreign = crashReport("crash-1.txt", createdMs: 1_000, kind: .foreign)
    private let killed = crashReport("crash-4.txt", createdMs: 4_000, kind: .unexpected)

    /// A controller whose start has read the new reports.
    private func controller(_ source: FakeCrashSource) async -> CrashController {
        let crashes = CrashController(source: source)
        await assertEventually { source.unseenTaken }
        await settle()
        return crashes
    }

    /// Gives the controller's tasks a moment, for the checks that nothing happens.
    private func settle() async {
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Opens the sheet of `report` and waits for its preview.
    private func openUpload(_ crashes: CrashController, _ report: CrashReport) async {
        crashes.openUpload(report)
        await assertEventually { crashes.local.upload?.preview != nil || crashes.local.upload?.unreadable == true }
    }

    func testUnexpectedExitsAreNeitherListedNorNoticedAndTheNewestCrashSpeaksForAll() {
        XCTAssertEqual(shownCrashes([native, killed, panic, foreign]), [panic, native, foreign])
        XCTAssertEqual(noticeReport([native, killed, panic]), panic)
        XCTAssertNil(noticeReport([killed]))
        XCTAssertNil(noticeReport([]))
    }

    func testTheNoticeNamesTheNewestNewCrashOnceAndCanBeDismissed() async {
        let source = FakeCrashSource([native, panic, killed])
        let crashes = await controller(source)
        XCTAssertEqual(crashes.local.notice, .crashed(panic))
        XCTAssertEqual(source.takeUnseen(), [], "the new reports are taken once")
        crashes.dismissNotice()
        XCTAssertNil(crashes.local.notice)
    }

    func testOnlyTheSystemEndingTheAppBringsNoNotice() async {
        let crashes = await controller(FakeCrashSource([killed]))
        XCTAssertNil(crashes.local.notice)
    }

    func testASwiftCrashBringsTheNoticeLikeAnyOther() async {
        let crashes = await controller(FakeCrashSource([foreign]))
        XCTAssertEqual(crashes.local.notice, .crashed(foreign))
    }

    func testTheSheetSendsExactlyThePreviewOfTheCommentAndOnlyOnSend() async {
        let source = FakeCrashSource([panic])
        let crashes = await controller(source)
        crashes.openUpload(panic)
        XCTAssertEqual(crashes.local.upload?.canSend, false, "nothing to send before the text is shown")
        crashes.send()
        await assertEventually { crashes.local.upload?.preview != nil }
        XCTAssertEqual(crashes.local.upload?.preview, crashPreview(panic, comment: ""))

        crashes.changeComment("I was talking")
        XCTAssertEqual(crashes.local.upload?.canSend, false, "the shown text is not the one of the new comment yet")
        await assertEventually { crashes.local.upload?.previewFor == "I was talking" }
        XCTAssertEqual(crashes.local.upload?.preview, crashPreview(panic, comment: "I was talking"))
        XCTAssertTrue(source.uploads.isEmpty)

        crashes.send()
        await assertEventually { crashes.local.upload == nil }
        XCTAssertEqual(source.uploads.map(\.id), [panic.id])
        XCTAssertEqual(source.uploads.map(\.comment), ["I was talking"])
        XCTAssertEqual(crashes.local.notice, .sent)
        XCTAssertEqual(crashes.local.status, .sent)
    }

    func testCancellingSendsNothing() async {
        let source = FakeCrashSource([panic])
        let crashes = await controller(source)
        await openUpload(crashes, panic)
        crashes.cancelUpload()
        await settle()
        XCTAssertNil(crashes.local.upload)
        XCTAssertTrue(source.uploads.isEmpty)
        XCTAssertEqual(crashes.local.notice, .crashed(panic))
    }

    func testAFailedUploadKeepsTheSheetOpenToTryAgain() async {
        let source = FakeCrashSource([panic])
        source.uploadWorks = false
        let crashes = await controller(source)
        await openUpload(crashes, panic)
        crashes.send()
        await assertEventually { crashes.local.upload?.failed == true }
        XCTAssertEqual(crashes.local.upload?.canSend, true)
        XCTAssertEqual(crashes.local.notice, .crashed(panic))

        source.uploadWorks = true
        crashes.send()
        await assertEventually { crashes.local.upload == nil }
        XCTAssertEqual(source.uploads.map(\.id), [panic.id])
        XCTAssertEqual(source.uploads.map(\.comment), [""])
    }

    func testAReportThatCannotBeReadCannotBeSent() async {
        let crashes = await controller(FakeCrashSource([panic]))
        await openUpload(crashes, native)
        XCTAssertEqual(crashes.local.upload?.unreadable, true)
        XCTAssertEqual(crashes.local.upload?.canSend, false)
    }

    func testTheListLeavesOutUnexpectedExitsAndDeletesOneOrAll() async {
        let source = FakeCrashSource([native, panic, killed])
        let crashes = await controller(source)
        crashes.loadReports()
        await assertEventually { crashes.local.reports == .loaded([self.panic, self.native]) }

        crashes.askDelete(panic)
        XCTAssertEqual(crashes.local.confirm, .one(panic))
        crashes.confirmDelete()
        await assertEventually { crashes.local.reports == .loaded([self.native]) }
        XCTAssertEqual(crashes.local.status, .deleted)
        XCTAssertNil(crashes.local.notice, "the notice of a deleted report is gone")

        crashes.askDeleteAll()
        crashes.cancelDelete()
        XCTAssertNil(crashes.local.confirm)
        crashes.askDeleteAll()
        crashes.confirmDelete()
        await assertEventually { crashes.local.reports == .loaded([]) }
        XCTAssertEqual(crashes.local.status, .deletedAll)
        XCTAssertTrue(source.reports.isEmpty)
    }

    func testASentReportIsMarkedInTheOpenList() async {
        let source = FakeCrashSource([panic], unseen: [])
        let crashes = await controller(source)
        crashes.loadReports()
        await assertEventually { crashes.local.reports == .loaded([self.panic]) }
        await openUpload(crashes, panic)
        crashes.send()
        await assertEventually {
            if case .loaded(let reports) = crashes.local.reports { return reports.first?.uploaded == true }
            return false
        }
        XCTAssertEqual(crashes.local.status, .sent)
        XCTAssertNil(crashes.local.notice, "there was no notice to change")
    }

    func testAnUnreadableListSaysSo() async {
        let source = FakeCrashSource([panic])
        source.listWorks = false
        let crashes = await controller(source)
        crashes.loadReports()
        await assertEventually { crashes.local.reports == .failed }
    }

    func testTimesAreWrittenInTheZoneAndLanguageGiven() {
        let clock = CrashClock(timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_GB"))
        // The system's own medium date and short time; the words between them change with iOS.
        let text = clock.format(1_700_000_000_000)
        XCTAssertTrue(text.hasPrefix("14 Nov 2023"), text)
        XCTAssertTrue(text.hasSuffix("22:13"), text)
    }
}
