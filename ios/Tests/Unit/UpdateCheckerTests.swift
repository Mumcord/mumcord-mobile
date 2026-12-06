// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

@testable import Mumcord

/// The daily update check (FR-5.102, AC-5.39) against a fake release source: GitHub is never asked.
@MainActor
final class UpdateCheckerTests: XCTestCase {
    private let release = AppInfo(appVersion: "0.2.0", engineVersion: "0.8.0 (6d2ac79e)", debuggable: false)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var logged: [String] = []

    private func checker(
        _ source: FakeReleaseSource,
        store: UpdateStore = InMemoryUpdateStore(),
        info: AppInfo? = nil
    ) -> UpdateChecker {
        UpdateChecker(
            info: info ?? release,
            source: source,
            store: store,
            clock: { [unowned self] in self.now },
            log: { [unowned self] in self.logged.append($0) }
        )
    }

    func testANewerReleaseIsFoundAndTheNextCheckWaitsADay() async {
        let source = FakeReleaseSource(.success(releaseJSON("0.3.0")))
        let updates = checker(source)
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(updates.available?.version.description, "0.3.0")
        XCTAssertEqual(source.asked, 1)

        now += checkInterval - 1
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 1, "at most once a day")
        now += 1
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 2)
    }

    func testWithTheSwitchOffNothingIsAsked() async {
        let source = FakeReleaseSource(.success(releaseJSON("0.3.0")))
        let updates = checker(source)
        await updates.checkIfDue(enabled: false)
        XCTAssertEqual(source.asked, 0)
        XCTAssertNil(updates.available)
    }

    func testDebugAndTestBuildsNeverAsk() async {
        let source = FakeReleaseSource(.success(releaseJSON("0.3.0")))
        await checker(source, info: AppInfo(appVersion: "0.2.0", engineVersion: "", debuggable: true)).checkIfDue(enabled: true)
        await checker(source, info: AppInfo(appVersion: "0.0.0-dryrun+0123456789ab", engineVersion: "", debuggable: false))
            .checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 0)
    }

    func testAFailureCountsAsACheckAndLogsOnlyItsKind() async {
        let source = FakeReleaseSource(.failure(URLError(.notConnectedToInternet)))
        let store = InMemoryUpdateStore()
        let updates = checker(source, store: store)
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(store.lastCheck, now)
        XCTAssertEqual(logged, ["update check failed: URLError -1009"])

        source.answer(with: .success(releaseJSON("0.3.0")))
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 1, "the next try is the next day")
        XCTAssertNil(updates.available)
    }

    func testAnInvalidAnswerKeepsWhatWasFound() async {
        let store = InMemoryUpdateStore(available: AvailableUpdate(version: ReleaseVersion(major: 0, minor: 3, patch: 0)))
        let source = FakeReleaseSource(.success(Data("{\"tag_name\": \"v9.9.9\"}".utf8)))
        let updates = checker(source, store: store)
        await updates.checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 1)
        XCTAssertEqual(updates.available?.version.description, "0.3.0")
        XCTAssertEqual(logged, ["update check failed: InvalidRelease"])
    }

    func testTwoReturnsToTheFrontAskOnce() async {
        let source = FakeReleaseSource(.success(releaseJSON("0.3.0")))
        let updates = checker(source)
        async let first: Void = updates.checkIfDue(enabled: true)
        async let second: Void = updates.checkIfDue(enabled: true)
        _ = await (first, second)
        XCTAssertEqual(source.asked, 1)
    }

    func testWhatWasFoundAndClosedIsKeptForTheNextStart() async {
        let defaults = UserDefaults(suiteName: "UpdateCheckerTests")!
        defaults.removePersistentDomain(forName: "UpdateCheckerTests")
        defer { defaults.removePersistentDomain(forName: "UpdateCheckerTests") }
        let source = FakeReleaseSource(.success(releaseJSON("0.3.0")))
        let first = checker(source, store: UserDefaultsUpdateStore(defaults: defaults))
        await first.checkIfDue(enabled: true)
        first.dismiss(ReleaseVersion(major: 0, minor: 3, patch: 0))

        let next = checker(source, store: UserDefaultsUpdateStore(defaults: defaults))
        XCTAssertEqual(next.available?.version.description, "0.3.0")
        XCTAssertEqual(next.dismissed?.description, "0.3.0")
        await next.checkIfDue(enabled: true)
        XCTAssertEqual(source.asked, 1, "the day of the last check is kept too")
    }
}
