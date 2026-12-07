// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// About Mumcord, its licences and the update notice (FR-5.100, FR-5.102) through the model,
/// against the fake engine and a fake release source.
@MainActor
final class AboutControllerTests: XCTestCase {
    private let box = EngineBox()
    private let info = AppInfo(
        appVersion: "0.2.0",
        engineVersion: "0.8.0 (6d2ac79e)",
        debuggable: false,
        testFlightURL: URL(string: "https://testflight.apple.com/join/AbCd1234")
    )

    private struct Notices: NoticesSource {
        var text: String?
        func read() throws -> String {
            guard let text else { throw CocoaError(.fileNoSuchFile) }
            return text
        }
    }

    private final class SwitchableNotices: NoticesSource, @unchecked Sendable {
        var text: String?
        func read() throws -> String {
            guard let text else { throw CocoaError(.fileReadUnknown) }
            return text
        }
    }

    /// A model on the server list as release 0.2.0, while GitHub's latest release is `latest`.
    private func make(
        latest: String = "0.3.0",
        notices: NoticesSource = Notices(text: "Mumcord Mobile notices\n\nInstrument Sans (font)\nOFL-1.1\n"),
        configure: @escaping @Sendable (FakeEngine) -> Void = { _ in }
    ) async -> (AppModel, FakeReleaseSource) {
        let store = makeStore(box, server: mockupVoiceServer(), servers: [savedServer(1, "Nordlicht")], configure: configure)
        let source = FakeReleaseSource(.success(releaseJSON(latest)))
        let model = PhoneFakes().makeModel(
            store: store,
            setupStore: InMemorySetupStore(firstStartDone: true),
            appInfo: info,
            updates: UpdateChecker(info: info, source: source, store: InMemoryUpdateStore()),
            notices: notices
        )
        await assertEventually { model.uiState.session.serversLoaded && model.uiState.session.mobileSettings != nil }
        return (model, source)
    }

    func testANewerReleaseIsOfferedWithTheTestFlightPageAndClosingItHidesIt() async throws {
        let (model, source) = await make()
        XCTAssertNil(model.about.update, "nothing before the check")
        model.about.checkIfDue()
        await assertEventually { model.about.update != nil }
        XCTAssertEqual(model.about.update?.version.description, "0.3.0")
        XCTAssertEqual(model.about.uiState.testFlightURL?.absoluteString, "https://testflight.apple.com/join/AbCd1234")

        model.about.dismissUpdate()
        XCTAssertNil(model.about.update)
        model.about.checkIfDue()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(source.asked, 1, "asked once")
        XCTAssertNil(model.about.update, "the closed version does not come back")
    }

    func testTheSameOrAnOlderReleaseIsNotOffered() async throws {
        let (model, source) = await make(latest: "0.2.0")
        model.about.checkIfDue()
        await assertEventually { source.asked == 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(model.about.update)
    }

    func testWithTheSwitchOffNothingIsAskedAndNoNoticeShows() async throws {
        let (model, source) = await make { $0.storedMobileSettings.updateCheck = false }
        model.about.checkIfDue()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(source.asked, 0)
        XCTAssertNil(model.about.update)
    }

    func testSwitchingTheCheckOffHidesAFoundRelease() async {
        let (model, _) = await make()
        model.about.checkIfDue()
        await assertEventually { model.about.update != nil }
        model.openMore()
        model.more.openSettings()
        model.more.changeMobile { $0.updateCheck = false }
        await assertEventually { model.about.update == nil }
        XCTAssertFalse(box.engine.storedMobileSettings.updateCheck, "saved in the engine")
    }

    func testAboutNamesTheVersionsAndLeadsToLicencesAndCrashReportsAndBack() async throws {
        let (model, _) = await make()
        model.openMore()
        model.more.openAbout()
        XCTAssertEqual(model.moreUiState?.page, .about)
        XCTAssertEqual(model.about.uiState.appVersion, "0.2.0")
        XCTAssertEqual(model.about.uiState.engineVersion, "0.8.0 (6d2ac79e)")
        XCTAssertEqual(model.about.uiState.sourceURL.absoluteString, "https://github.com/Mumcord/mumcord-mobile/tree/v0.2.0")

        model.openLicences()
        XCTAssertEqual(model.moreUiState?.page, .licences)
        await assertEventually { model.about.licences != .loading }
        XCTAssertEqual(model.about.licences, .loaded([
            NoticeBlock(text: "Mumcord Mobile notices"),
            NoticeBlock(text: "Instrument Sans (font)\nOFL-1.1"),
        ]))
        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .about)

        model.openCrashReports()
        XCTAssertEqual(model.moreUiState?.page, .crashReports)
        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .about)
        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .main)
    }

    func testUnreadableLicencesCanBeReadAgain() async {
        let notices = SwitchableNotices()
        let (model, _) = await make(notices: notices)
        model.openLicences()
        await assertEventually { model.about.licences == .failed }
        notices.text = "Fonts"
        model.about.loadLicences()
        await assertEventually { model.about.licences == .loaded([NoticeBlock(text: "Fonts")]) }
    }

    func testTheNoticesAreSplitIntoBlocksWithTheirRuleLinesAsHeadings() {
        let text = """
        Mumcord Mobile contains the following third-party material.\r
        \r
        --------------------------------------------------------------------------------
        Instrument Sans (font, design/fonts/instrument-sans)
        --------------------------------------------------------------------------------
          \t
        License: SIL Open Font License, Version 1.1 (OFL-1.1)
            Indented line


        """
        XCTAssertEqual(noticeBlocks(text), [
            NoticeBlock(text: "Mumcord Mobile contains the following third-party material."),
            NoticeBlock(text: "Instrument Sans (font, design/fonts/instrument-sans)", heading: true),
            NoticeBlock(text: "License: SIL Open Font License, Version 1.1 (OFL-1.1)\n    Indented line"),
        ])
    }

    func testTheAppCarriesItsNotices() throws {
        let text = try BundledNotices().read()
        XCTAssertTrue(text.contains("Instrument Sans"))
        XCTAssertTrue(text.contains("(development build)"), "a build without generated notices says so")
    }
}
