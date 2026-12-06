// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

@testable import Mumcord

/// The rules of the update check (FR-5.102): versions, the daily interval, when the notice
/// shows, and the TestFlight page of the build.
final class UpdateRulesTests: XCTestCase {
    private func v(_ text: String) -> ReleaseVersion { ReleaseVersion(text)! }

    func testReleaseVersionsCompareByNumberNotByText() {
        XCTAssertGreaterThan(v("0.10.0"), v("0.9.9"))
        XCTAssertGreaterThan(v("1.0.0"), v("0.99.99"))
        XCTAssertGreaterThan(v("0.2.1"), v("0.2.0"))
        XCTAssertEqual(ReleaseVersion(tag: "v0.3.0"), v("0.3.0"))
        XCTAssertEqual(v("0.3.0").tag, "v0.3.0")
    }

    func testOnlyPlainReleaseVersionsAreRead() {
        for text in ["", "0.3", "0.3.0.1", "00.3.0", "0.3.0-rc1", "0.0.0-dryrun+0123456789ab", "v0.3.0", "1234567890.0.0", "0.-1.0", "٣.0.0", " 0.3.0"] {
            XCTAssertNil(ReleaseVersion(text), text)
        }
        XCTAssertNil(ReleaseVersion(tag: "0.3.0"))
        XCTAssertNil(ReleaseVersion(tag: "v0.3.0-rc1"))
    }

    func testDebugAndTestBuildsHaveNoReleaseVersion() {
        XCTAssertNil(AppInfo(appVersion: "0.1.0", engineVersion: "0.8.0 (6d2ac79e)", debuggable: true).releaseVersion)
        XCTAssertNil(AppInfo(appVersion: "0.0.0-dryrun+0123456789ab", engineVersion: "", debuggable: false).releaseVersion)
        XCTAssertEqual(AppInfo(appVersion: "0.3.0", engineVersion: "", debuggable: false).releaseVersion, v("0.3.0"))
    }

    func testTheSourceLinkNamesTheTagOfAReleaseBuild() {
        XCTAssertEqual(
            AppInfo(appVersion: "0.3.0", engineVersion: "", debuggable: false).sourceURL.absoluteString,
            "https://github.com/Mumcord/mumcord-mobile/tree/v0.3.0"
        )
        XCTAssertEqual(
            AppInfo(appVersion: "0.1.0", engineVersion: "", debuggable: true).sourceURL.absoluteString,
            "https://github.com/Mumcord/mumcord-mobile"
        )
    }

    func testACheckIsDueADayAfterTheLastOne() {
        let last = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(isCheckDue(now: last, lastCheck: nil))
        XCTAssertFalse(isCheckDue(now: last.addingTimeInterval(checkInterval - 1), lastCheck: last))
        XCTAssertTrue(isCheckDue(now: last.addingTimeInterval(checkInterval), lastCheck: last))
        // A clock set back does not stop the checks.
        XCTAssertTrue(isCheckDue(now: last.addingTimeInterval(-500), lastCheck: last))
    }

    func testTheNoticeShowsOnlyANewerReleaseWithTheSwitchOnUntilItIsClosed() {
        let update = AvailableUpdate(version: v("0.3.0"))
        XCTAssertEqual(updateNotice(installed: v("0.2.0"), enabled: true, available: update, dismissed: nil), update)
        XCTAssertNil(updateNotice(installed: v("0.2.0"), enabled: false, available: update, dismissed: nil))
        XCTAssertNil(updateNotice(installed: v("0.3.0"), enabled: true, available: update, dismissed: nil))
        XCTAssertNil(updateNotice(installed: v("0.4.0"), enabled: true, available: update, dismissed: nil))
        XCTAssertNil(updateNotice(installed: nil, enabled: true, available: update, dismissed: nil))
        XCTAssertNil(updateNotice(installed: v("0.2.0"), enabled: true, available: update, dismissed: v("0.3.0")))
        // Closing an older notice does not hide a newer one.
        XCTAssertEqual(updateNotice(installed: v("0.2.0"), enabled: true, available: update, dismissed: v("0.2.5")), update)
    }

    func testTheTestFlightPageComesFromTheBuildAndMustBeHttps() {
        XCTAssertEqual(
            AppInfo.testFlightURL("https://testflight.apple.com/join/AbCd1234")?.absoluteString,
            "https://testflight.apple.com/join/AbCd1234"
        )
        // The build setting is empty until TestFlight is set up: no page, no action.
        for value: Any? in [nil, "", "   ", "http://testflight.apple.com/join/AbCd1234", "itms-beta://x", "https://", 42] {
            XCTAssertNil(AppInfo.testFlightURL(value), String(describing: value))
        }
    }

    func testTheUnsetBuildSettingLeavesThisBuildWithoutAPage() {
        // The test host is a debug build without MUMCORD_TESTFLIGHT_URL.
        let info = AppInfo.ofThisBuild()
        XCTAssertNil(info.testFlightURL)
        XCTAssertTrue(info.debuggable)
        XCTAssertNil(info.releaseVersion, "a debug build never asks")
        XCTAssertFalse(info.engineVersion.isEmpty)
    }
}
