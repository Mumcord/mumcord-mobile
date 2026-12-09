// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// The More tab (activity badge, settings) through the model, against the fake engine.
@MainActor
final class MoreControllerTests: XCTestCase {
    private let box = EngineBox()
    private let messageSettings = InMemoryMessageNotificationSettings()
    private let speaker = AudioOutput(id: OutputId.speaker, kind: .speaker, name: "")
    private let earpiece = AudioOutput(id: OutputId.earpiece, kind: .earpiece, name: "")

    private var engine: FakeEngine { box.engine }

    /// A model that is already connected to the mockup server, on a phone with these outputs.
    private func makeConnected(
        outputs: [AudioOutput] = [],
        messageSettings: ((SessionStore) -> MessageNotificationSettings)? = nil,
        configure: @escaping @Sendable (FakeEngine) -> Void = { _ in }
    ) async -> AppModel {
        let store = makeStore(box, server: mockupVoiceServer(), servers: [savedServer(1, "Nordlicht")], configure: configure)
        let device = FakeOutputDevice(OutputState(available: outputs, current: outputs.first))
        let model = PhoneFakes().makeModel(
            store: store,
            setupStore: InMemorySetupStore(firstStartDone: true),
            messageSettings: messageSettings?(store) ?? self.messageSettings,
            outputs: outputs.isEmpty ? nil : VoiceOutput(store: store, outputs: SessionOutputs(device: device))
        )
        await assertEventually { model.uiState.session.serversLoaded }
        model.connect(1)
        await assertEventually { model.moreUiState != nil }
        return model
    }

    private func settings(_ model: AppModel) -> SettingsUiState? {
        model.moreUiState?.settings
    }

    /// What the settings screen does while it is shown: reads the voice settings. Cancelled at
    /// the end of the test.
    private func watchVoiceQuality(_ model: AppModel) {
        let watching = Task { await model.more.voiceQuality.watch() }
        addTeardownBlock { watching.cancel() }
    }

    private func activity(_ id: UInt64, isSelf: Bool = false) -> BridgeEvent {
        .activityAdded(entry: ActivityEntry(
            id: id,
            kind: isSelf ? .moved : .joined,
            session: UInt32(id),
            name: "Person \(id)",
            isSelf: isSelf,
            channelId: Mockup.gaming,
            channelName: "Gaming",
            atMs: Int64(id)
        ))
    }

    // MARK: Settings

    func testTheSettingsOpenFromMoreWithTheDefaultsOfTheSpecification() async throws {
        let model = await makeConnected()
        XCTAssertNil(settings(model), "closed at first")

        model.selectTab(.more)
        model.more.openSettings()
        watchVoiceQuality(model)
        await assertEventually { self.settings(model)?.voiceQuality != nil }

        let shown = try XCTUnwrap(settings(model))
        XCTAssertFalse(shown.mobile.mobileDataAutoplayStreams, "Start streams automatically")
        XCTAssertTrue(shown.mobile.mobileDataLoadMedia, "Load images and GIFs")
        XCTAssertFalse(shown.mobile.mobileDataReducedVoice, "Reduced voice quality")
        XCTAssertFalse(shown.mobile.idleDisconnect, "Disconnect when alone")
        XCTAssertTrue(shown.app.notifyPrivateMessages, "Private messages")
        XCTAssertTrue(shown.app.notifyMentions, "Mentions")
        XCTAssertFalse(shown.senderOnly, "Show sender only")
        XCTAssertNil(shown.app.historyMaxAgeDays, "history is kept")
        XCTAssertEqual(shown.talkMode, .voiceActivity)
        XCTAssertEqual(shown.voiceQuality?.noiseSuppression, .standard, "read from the engine")
        XCTAssertEqual(shown.voiceQuality?.bitrate, bitrateSlider(cap: 96, serverMaxKbps: 128), "96 kbit/s by default")
        XCTAssertFalse(shown.hasEarpiece, "this phone has no earpiece")

        model.more.back()
        XCTAssertNil(settings(model))
        XCTAssertEqual(model.moreUiState?.page, .main)
    }

    func testEverySwitchIsSavedAtOnceAndLeavesTheOthersAlone() async throws {
        let model = await makeConnected()
        let before = engine.storedMobileSettings
        model.more.openSettings()
        watchVoiceQuality(model)

        model.more.changeMobile { $0.mobileDataAutoplayStreams = true }
        model.more.changeMobile { $0.mobileDataLoadMedia = false }
        model.more.changeMobile { $0.mobileDataReducedVoice = true }
        model.more.changeMobile { $0.idleDisconnect = true }
        model.more.changeApp { $0.notifyPrivateMessages = false }
        model.more.changeApp { $0.notifyMentions = false }
        model.more.selectNoiseSuppression(.advanced)
        model.more.setSenderOnly(true)

        var expected = before
        expected.mobileDataAutoplayStreams = true
        expected.mobileDataLoadMedia = false
        expected.mobileDataReducedVoice = true
        expected.idleDisconnect = true
        await assertEventually {
            self.engine.storedMobileSettings == expected && !self.engine.storedAppSettings.notifyMentions
                && self.engine.noiseSuppression == .advanced
        }
        XCTAssertFalse(engine.storedAppSettings.notifyPrivateMessages)
        XCTAssertTrue(engine.storedAppSettings.linkPreviews, "the other shared settings stay")
        XCTAssertTrue(messageSettings.senderOnly)

        await assertEventually { self.settings(model)?.senderOnly == true && self.settings(model)?.app == self.engine.storedAppSettings }
        let shown = try XCTUnwrap(settings(model))
        XCTAssertEqual(shown.mobile, expected, "the screen shows what was saved")
        XCTAssertEqual(shown.voiceQuality?.noiseSuppression, .advanced)
    }

    /// "Show sender only" is saved by the notification settings, the other switches by the More
    /// tab: two writers of the same record, which must not save over each other.
    func testASwitchAndShowSenderOnlyFlippedTogetherAreBothSaved() async {
        let model = await makeConnected(
            messageSettings: { EngineMessageNotificationSettings(store: $0) },
            configure: { $0.mobileSettingsSaveDelay = .milliseconds(50) }
        )
        model.more.openSettings()

        model.more.changeMobile { $0.idleDisconnect = true }
        model.more.setSenderOnly(true)

        await assertEventually("both switches are stored") { self.engine.mobileSettingsSaves == 2 }
        XCTAssertTrue(engine.storedMobileSettings.idleDisconnect, "both switches are stored")
        XCTAssertTrue(engine.storedMobileSettings.notifySenderOnly, "both switches are stored")
        // The screen follows a save once the engine has it, so it is waited for, not read at once.
        await assertEventually("the screen shows what was saved") {
            self.settings(model)?.mobile == self.engine.storedMobileSettings
        }
    }

    /// Every flip of "Show sender only" is saved in the order it was made, so the last one stays.
    func testShowSenderOnlyFlippedQuicklyEndsAsItWasLeft() async {
        let model = await makeConnected(
            messageSettings: { EngineMessageNotificationSettings(store: $0) },
            configure: { $0.mobileSettingsSaveDelay = .milliseconds(5) }
        )
        model.more.openSettings()

        let flips = [true, false, true, false, true, false]
        for senderOnly in flips {
            model.more.setSenderOnly(senderOnly)
        }

        await assertEventually("every flip is saved") { self.engine.mobileSettingsSaves == flips.count }
        XCTAssertFalse(engine.storedMobileSettings.notifySenderOnly, "the last flip is stored")
        XCTAssertFalse(model.more.senderOnly, "the switch shows the last flip")
        await assertEventually("the screen shows what was saved") {
            self.settings(model)?.mobile == self.engine.storedMobileSettings
        }
    }

    func testShowSenderOnlyChangesItsValueBothWays() async {
        let model = await makeConnected()
        model.more.openSettings()
        await assertEventually { self.settings(model) != nil }
        XCTAssertEqual(settings(model)?.senderOnly, false)

        model.more.setSenderOnly(true)
        XCTAssertTrue(messageSettings.senderOnly)
        await assertEventually { self.settings(model)?.senderOnly == true }

        model.more.setSenderOnly(false)
        XCTAssertFalse(messageSettings.senderOnly)
        await assertEventually { self.settings(model)?.senderOnly == false }
    }

    func testShowSenderOnlyOutlivesTheConnection() async {
        let model = await makeConnected()
        model.more.setSenderOnly(true)
        await assertEventually { model.more.senderOnly }
        model.disconnect()
        await assertEventually { model.moreUiState == nil }
        XCTAssertTrue(model.more.senderOnly)
    }

    func testAChoiceFromASheetIsSavedAndClosesIt() async {
        let model = await makeConnected(outputs: [speaker, earpiece])
        model.more.openSettings()
        // The phone's outputs arrive on their own; the settings no longer wait for anything else.
        await assertEventually { self.settings(model)?.hasEarpiece == true }

        model.more.openSheet(.talkMode)
        XCTAssertEqual(settings(model)?.sheet, .talkMode)
        model.more.selectTalkMode(.pushToTalk)
        XCTAssertNil(settings(model)?.sheet)
        await assertEventually { self.engine.currentTalkMode == .pushToTalk && self.settings(model)?.talkMode == .pushToTalk }

        // "Always on" is the third choice of the same sheet.
        model.more.openSheet(.talkMode)
        model.more.selectTalkMode(.continuous)
        XCTAssertNil(settings(model)?.sheet)
        await assertEventually { self.engine.currentTalkMode == .continuous && self.settings(model)?.talkMode == .continuous }

        model.more.openSheet(.historyAge)
        model.more.selectHistoryAge(30)
        XCTAssertNil(settings(model)?.sheet)
        await assertEventually {
            self.engine.storedAppSettings.historyMaxAgeDays == 30 && self.settings(model)?.app.historyMaxAgeDays == 30
        }
        model.more.selectHistoryAge(nil)
        await assertEventually { self.settings(model)?.app.historyMaxAgeDays == nil }
        XCTAssertNil(engine.storedAppSettings.historyMaxAgeDays)

        model.more.openSheet(.previewCache)
        model.more.selectPreviewCacheDays(nil)
        XCTAssertNil(settings(model)?.sheet)
        await assertEventually { self.engine.storedAppSettings.previewCacheDays == nil }

        model.more.openSheet(.defaultOutput)
        model.more.selectDefaultOutput(.earpiece)
        XCTAssertNil(settings(model)?.sheet)
        await assertEventually { self.engine.storedMobileSettings.defaultOutput == .earpiece }
    }

    func testALevelChosenWhileTheVoiceSettingsAreReadWins() async {
        let model = await makeConnected()
        model.more.openSettings()
        watchVoiceQuality(model)
        model.more.selectNoiseSuppression(.off)
        await assertEventually { self.engine.noiseSuppression == .off }
        await assertEventually { self.settings(model)?.voiceQuality?.noiseSuppression == .off }
    }

    func testANoiseSuppressionLevelThatCannotBeSavedIsReported() async {
        let model = await makeConnected()
        model.more.openSettings()
        watchVoiceQuality(model)
        await assertEventually { self.settings(model)?.voiceQuality != nil }

        engine.voiceSettingsFailure = .Internal(detail: "disk full")
        model.more.selectNoiseSuppression(.light)
        XCTAssertEqual(settings(model)?.voiceQuality?.noiseSuppression, .light, "shown at once")
        await assertEventually { model.uiState.connected?.denied != nil }
        XCTAssertEqual(engine.noiseSuppression, .standard)
    }

    func testAPhoneSettingThatCannotBeSavedStaysAsItWasAndIsReported() async {
        let model = await makeConnected()
        model.more.openSettings()
        await assertEventually { self.settings(model) != nil }
        let before = engine.storedMobileSettings
        XCTAssertNil(model.uiState.connected?.denied)

        engine.settingsSaveFailure = .Internal(detail: "disk full")
        model.more.changeMobile { $0.idleDisconnect = true }
        await assertEventually { model.uiState.connected?.denied != nil }
        XCTAssertEqual(engine.storedMobileSettings, before)
        XCTAssertEqual(settings(model)?.mobile, before, "the switch shows what is stored")

        model.more.changeMobile { $0.idleDisconnect = true }
        await assertEventually { self.settings(model)?.mobile.idleDisconnect == true }
        XCTAssertTrue(engine.storedMobileSettings.idleDisconnect, "the next change is saved again")
    }

    func testASharedSettingThatCannotBeSavedStaysAsItWasAndIsReported() async {
        let model = await makeConnected()
        model.more.openSettings()
        await assertEventually { self.settings(model) != nil }
        let before = engine.storedAppSettings
        XCTAssertNil(model.uiState.connected?.denied)

        engine.settingsSaveFailure = .Internal(detail: "disk full")
        model.more.changeApp { $0.notifyMentions = false }
        await assertEventually { model.uiState.connected?.denied != nil }
        XCTAssertEqual(engine.storedAppSettings, before)
        XCTAssertEqual(settings(model)?.app, before, "the switch shows what is stored")

        model.more.changeApp { $0.notifyMentions = false }
        await assertEventually { self.settings(model)?.app.notifyMentions == false }
        XCTAssertFalse(engine.storedAppSettings.notifyMentions, "the next change is saved again")
    }

    // MARK: Content filter

    func testHideOffensiveWordsIsOffAfterAFreshInstallAndSavedAtOnce() async throws {
        let model = await makeConnected()
        model.more.openSettings()
        await assertEventually { self.settings(model) != nil }
        XCTAssertEqual(settings(model)?.contentFilter, ContentFilterSettings(enabled: false, ownWords: []))
        XCTAssertEqual(engine.contentFilterLanguages, [currentEmojiLanguage()], "the shown language picks the built-in list")

        model.more.setHideOffensiveWords(true)
        await assertEventually { self.settings(model)?.contentFilter.enabled == true }
        XCTAssertTrue(engine.storedContentFilter.enabled)
    }

    func testImportingTheStandardListAsksWithTheCountAndSkipsOwnWords() async throws {
        let model = await makeConnected()
        engine.builtInWords = ["darn", "Heck", "blast"]
        _ = try await engine.setContentFilter(settings: ContentFilterSettings(enabled: true, ownWords: ["heck"]))
        model.more.openSettings()
        model.more.openOwnWords()
        await assertEventually { model.moreUiState?.ownWords?.words == ["heck"] }
        XCTAssertNil(model.moreUiState?.ownWords?.importCount, "nothing asked yet")

        model.more.requestImportStandardWords()
        await assertEventually { model.moreUiState?.ownWords?.importCount == 2 }
        model.more.cancelImportStandardWords()
        XCTAssertNil(model.moreUiState?.ownWords?.importCount)
        XCTAssertEqual(engine.storedContentFilter.ownWords, ["heck"])

        model.more.requestImportStandardWords()
        await assertEventually { model.moreUiState?.ownWords?.importCount == 2 }
        model.more.confirmImportStandardWords()
        XCTAssertNil(model.moreUiState?.ownWords?.importCount)
        await assertEventually { model.moreUiState?.ownWords?.words == ["heck", "darn", "blast"] }
        XCTAssertEqual(engine.storedContentFilter.ownWords, ["heck", "darn", "blast"])

        // Asked again, there is nothing left to add.
        model.more.requestImportStandardWords()
        await assertEventually { model.moreUiState?.ownWords?.importCount == 0 }
    }

    func testOwnWordsAreAddedRemovedAndAWordTheBridgeRefusesIsSaid() async throws {
        let model = await makeConnected()
        model.more.openSettings()
        model.more.openOwnWords()
        await assertEventually { model.moreUiState?.ownWords != nil }
        XCTAssertEqual(model.moreUiState?.ownWords?.words, [])
        XCTAssertEqual(model.moreUiState?.ownWords?.canAdd, false, "nothing typed")

        model.more.changeWordDraft("  Brokkoli ")
        XCTAssertEqual(model.moreUiState?.ownWords?.canAdd, true)
        model.more.addOwnWord()
        await assertEventually { model.moreUiState?.ownWords?.words == ["Brokkoli"] }
        XCTAssertEqual(model.moreUiState?.ownWords?.draft, "", "the field is emptied")
        model.more.changeWordDraft("brokkoli")
        XCTAssertEqual(model.moreUiState?.ownWords?.canAdd, false, "already in the list")

        model.more.changeWordDraft("!!!")
        model.more.addOwnWord()
        await assertEventually { model.moreUiState?.ownWords?.refused == true }
        XCTAssertEqual(engine.storedContentFilter.ownWords, ["Brokkoli"])
        model.more.changeWordDraft("!!")
        XCTAssertEqual(model.moreUiState?.ownWords?.refused, false, "typing again clears the refusal")

        model.more.removeOwnWord("Brokkoli")
        await assertEventually { model.moreUiState?.ownWords?.words == [] }
        XCTAssertEqual(engine.storedContentFilter.ownWords, [])

        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .settings, "back leads to the settings")
    }

    func testVoiceSettingsThatCannotBeReadAreReportedAndTheRowStaysAway() async {
        let model = await makeConnected(configure: { $0.voiceSettingsFailure = .Internal(detail: "disk full") })
        model.more.openSettings()
        watchVoiceQuality(model)
        await assertEventually { model.uiState.connected?.denied != nil }
        XCTAssertNotNil(settings(model), "the other settings are shown")
        XCTAssertNil(settings(model)?.voiceQuality)
    }

    func testBringingAnotherTabToTheFrontClosesTheSheet() async {
        let model = await makeConnected()
        model.selectTab(.more)
        model.more.openSettings()
        model.more.openSheet(.historyAge)
        model.showTab(.messages)
        XCTAssertNil(model.more.local.sheet)
    }

    // MARK: Activity

    func testTheActivityBadgeCountsWhatOthersDidUntilTheLogIsOpened() async {
        let model = await makeConnected()
        XCTAssertEqual(model.moreUiState?.activityBadge, 0)

        engine.emit(activity(1))
        engine.emit(activity(2))
        engine.emit(activity(3, isSelf: true))
        await assertEventually { model.moreUiState?.activity.map(\.id) == [3, 2, 1] }
        XCTAssertEqual(model.moreUiState?.activityBadge, 2, "the user's own move is not news")

        model.more.openActivity()
        engine.emit(activity(4))
        await assertEventually { model.moreUiState?.activity.count == 4 }
        XCTAssertEqual(model.moreUiState?.page, .activity)
        XCTAssertEqual(model.moreUiState?.activityBadge, 0)

        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .main)
        XCTAssertEqual(model.moreUiState?.activityBadge, 0, "seen while the log was open")

        engine.emit(activity(5))
        await assertEventually { model.moreUiState?.activityBadge == 1 }
    }

    func testTheEndOfTheConnectionStartsTheMoreTabAfresh() async {
        let model = await makeConnected()
        engine.emit(activity(1))
        model.more.openActivity()
        model.more.selectFilter(.streams)
        XCTAssertEqual(model.moreUiState?.filter, .streams)

        model.disconnect()
        await assertEventually { model.more.local == MoreLocal() }
        XCTAssertNil(model.moreUiState)
        XCTAssertEqual(model.uiState.session.activity, [])
    }

    // MARK: Language

    /// A model on the server list whose app has this language in the system settings.
    private func makeWithLanguage(
        _ preferences: [String]?,
        configure: @escaping @Sendable (FakeEngine) -> Void = { _ in }
    ) async -> AppModel {
        let store = makeStore(box, server: mockupVoiceServer(), servers: [savedServer(1, "Nordlicht")], configure: configure)
        let model = PhoneFakes().makeModel(
            store: store,
            setupStore: InMemorySetupStore(firstStartDone: true),
            languages: AppLanguages { preferences }
        )
        await assertEventually { model.uiState.session.appSettings != nil }
        return model
    }

    func testTheLanguageOfTheSystemSettingsIsSavedAsTheSharedSetting() async {
        let model = await makeWithLanguage(["de-AT"])
        await assertEventually { self.engine.storedAppSettings.language == "de" }
        await assertEventually { model.uiState.session.appSettings?.language == "de" }
    }

    func testFollowingThePhoneAgainClearsTheSavedLanguage() async {
        _ = await makeWithLanguage(nil) { $0.storedAppSettings.language = "fr" }
        await assertEventually { self.engine.storedAppSettings.language == nil }
    }

    // MARK: The server list's More screen

    /// A model on the server list, not connected.
    private func makeOnServerList() async -> AppModel {
        let store = makeStore(box, server: mockupVoiceServer(), servers: [savedServer(1, "Nordlicht")])
        let model = PhoneFakes().makeModel(
            store: store,
            setupStore: InMemorySetupStore(firstStartDone: true),
            messageSettings: messageSettings
        )
        await assertEventually { model.uiState.session.serversLoaded && model.uiState.session.appSettings != nil }
        return model
    }

    func testTheSettingsIconOpensTheMoreScreenWithoutAConnectionAndBackLeadsToTheList() async throws {
        let model = await makeOnServerList()
        XCTAssertEqual(model.uiState.screen, .serverList)
        XCTAssertNil(model.moreUiState)

        model.toggleEditing()
        model.openMore()
        XCTAssertEqual(model.uiState.screen, .more)
        XCTAssertFalse(model.uiState.editing, "the list is no longer edited behind it")
        let more = try XCTUnwrap(model.moreUiState)
        XCTAssertFalse(more.connected)
        XCTAssertNil(more.profile)

        model.identities.open()
        XCTAssertEqual(model.uiState.screen, .identities)
        model.identities.close()
        XCTAssertEqual(model.uiState.screen, .more, "the identities lead back to the More screen")

        model.more.openThemes()
        await assertEventually { model.moreUiState?.themes != nil }
        model.more.back()
        XCTAssertEqual(model.moreUiState?.page, .main)

        model.closeMore()
        XCTAssertEqual(model.uiState.screen, .serverList)
        XCTAssertNil(model.moreUiState)
    }

    /// Every saved setting is a new state of the session; without a connection none of them may
    /// close the settings again.
    func testSettingsChangedWithoutAConnectionAreSavedAndTheScreenStaysOpen() async throws {
        let model = await makeOnServerList()
        model.openMore()
        model.more.openSettings()
        watchVoiceQuality(model)
        await assertEventually { self.settings(model)?.voiceQuality != nil }

        model.more.changeMobile { $0.idleDisconnect = true }
        model.more.changeApp { $0.notifyMentions = false }
        model.more.selectNoiseSuppression(.off)
        model.more.selectTalkMode(.pushToTalk)
        await assertEventually {
            self.engine.storedMobileSettings.idleDisconnect && !self.engine.storedAppSettings.notifyMentions
                && self.engine.noiseSuppression == .off && model.uiState.session.talkMode == .pushToTalk
        }
        await assertEventually { self.settings(model)?.mobile.idleDisconnect == true }
        let shown = try XCTUnwrap(settings(model))
        XCTAssertEqual(model.moreUiState?.page, .settings)
        XCTAssertFalse(shown.connected)
        XCTAssertFalse(shown.hasEarpiece)
        XCTAssertEqual(shown.talkMode, .pushToTalk)
    }

    func testAFailedSettingWithoutAConnectionIsNotKeptForTheNextConnection() async {
        let model = await makeOnServerList()
        model.openMore()
        model.more.openSettings()
        model.store.reportFailure()
        XCTAssertNil(model.uiState.session.denied, "no banner without a server, and none later")
    }

    func testAConnectionClosesTheMoreScreenAndItsEndLeadsToTheList() async {
        let model = await makeOnServerList()
        model.openMore()
        model.more.openSettings()

        model.connect(1)
        await assertEventually { model.uiState.screen == .channels }
        await assertEventually { model.more.local == MoreLocal() }
        XCTAssertEqual(model.moreUiState?.connected, true)

        model.disconnect()
        await assertEventually { model.uiState.screen == .serverList }
    }

    func testClearNowEmptiesThePreviewCacheAndSaysHowMuchItFreed() async {
        let model = await makeConnected()
        model.more.openSettings()
        engine.previewCacheBytes = 2_048
        model.more.clearPreviewCache()
        await assertEventually { self.settings(model)?.previewCacheCleared == 2_048 }
        XCTAssertEqual(engine.previewCacheBytes, 0)
    }
}
