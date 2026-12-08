// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import XCTest

@testable import Mumcord

/// Noise suppression level, bitrate, Music quality, low-latency mode and channel profiles
/// (mobile issues #48, #49), through the model against the fake engine.
@MainActor
final class VoiceQualityTests: XCTestCase {
    private let box = EngineBox()

    private var engine: FakeEngine { box.engine }

    private func makeConnected() async -> AppModel {
        let store = makeStore(box, server: mockupVoiceServer(), servers: [savedServer(1, "Nordlicht")])
        let model = PhoneFakes().makeModel(store: store, setupStore: InMemorySetupStore(firstStartDone: true))
        await assertEventually { model.uiState.session.serversLoaded }
        model.connect(1)
        await assertEventually { model.moreUiState != nil }
        return model
    }

    /// What the settings screen and the voice view do while they are shown.
    private func watch(_ model: AppModel) {
        let watching = Task { await model.more.voiceQuality.watch() }
        addTeardownBlock { watching.cancel() }
    }

    private func quality(_ model: AppModel) -> VoiceQualityUiState { model.voiceQualityUiState }

    func testTheSliderRunsFrom16ToTheServersMaximumWithMaxAtTheFarRight() {
        let slider = bitrateSlider(cap: 96, serverMaxKbps: 128)
        XCTAssertEqual(slider.fraction, 80.0 / 112.0, accuracy: 0.001)
        XCTAssertFalse(slider.atMax)
        XCTAssertEqual(slider.cap(at: 0), 16)
        XCTAssertEqual(slider.cap(at: 0.5), 72)
        XCTAssertNil(slider.cap(at: 1), "the far right is Max")
        XCTAssertTrue(bitrateSlider(cap: nil, serverMaxKbps: 128).atMax)
        XCTAssertTrue(bitrateSlider(cap: 256, serverMaxKbps: 128).atMax, "a cap above the maximum shows as Max")
        let unknown = bitrateSlider(cap: 96, serverMaxKbps: nil)
        XCTAssertFalse(unknown.maxKnown)
        XCTAssertEqual(unknown.maxKbps, 510, "Opus' limit while the server says nothing")
    }

    func testThePresetsAreTheDesktopsAndAChangedProfileIsNone() {
        XCTAssertEqual(ChannelAudioPreset.of(ChannelAudioProfile(musicQuality: nil, lowLatency: nil, bitrateKbps: nil)), .voice)
        XCTAssertEqual(ChannelAudioPreset.of(ChannelAudioProfile(musicQuality: true, lowLatency: nil, bitrateKbps: 510)), .music)
        XCTAssertEqual(ChannelAudioPreset.of(ChannelAudioProfile(musicQuality: nil, lowLatency: true, bitrateKbps: nil)), .jam)
        XCTAssertNil(ChannelAudioPreset.of(ChannelAudioProfile(musicQuality: true, lowLatency: nil, bitrateKbps: 64)))
    }

    func testTheSettingsShowTheEnginesValuesAndTheBitrateSentNow() async throws {
        let model = await makeConnected()
        XCTAssertNil(quality(model).settings, "nothing is read while nothing shows it")
        watch(model)
        await assertEventually { self.quality(model).settings?.sendingNowKbps != nil }

        let settings = try XCTUnwrap(quality(model).settings)
        XCTAssertEqual(settings.noiseSuppression, .standard)
        XCTAssertEqual(settings.bitrate, bitrateSlider(cap: 96, serverMaxKbps: 128))
        XCTAssertEqual(settings.sendingNowKbps, 72)
        XCTAssertFalse(settings.musicQuality || settings.lowLatency)

        engine.link = VoiceLink(pingMs: 30, lossPermille: 0, sendBitrateKbps: 40, serverLimitKbps: 128, bandwidthKbps: 55, bandwidthPermille: 430)
        await assertEventually { self.quality(model).settings?.sendingNowKbps == 40 }
        XCTAssertEqual(quality(model).pingMs, 30, "the voice view's chip")
    }

    func testTheSwitchesAndTheBitrateAreSaved() async throws {
        let model = await makeConnected()
        watch(model)
        await assertEventually { self.quality(model).settings != nil }

        model.more.voiceQuality.setLowLatency(true)
        model.more.voiceQuality.dragBitrate(40)
        await assertEventually { self.engine.voiceQuality == VoiceQualitySettings(musicQuality: false, lowLatency: true, bitrateKbps: 40) }

        // Dragging on: the newest value is the one that stays.
        model.more.voiceQuality.dragBitrate(50)
        model.more.voiceQuality.dragBitrate(60)
        model.more.voiceQuality.dragBitrate(nil)
        await assertEventually { self.engine.voiceQuality.bitrateKbps == nil && model.more.voiceQuality.local.bitrateDrag == nil }
        let shown = try XCTUnwrap(quality(model).settings)
        XCTAssertTrue(shown.bitrate.atMax)
        XCTAssertTrue(shown.musicQuality, "low-latency mode includes Music quality")
    }

    func testLowLatencyWarnsOnTheSpeakerAndOnMobileData() async throws {
        let model = await makeConnected()
        watch(model)
        model.more.voiceQuality.setLowLatency(true)
        await assertEventually { self.quality(model).settings?.lowLatency == true }
        let controller = model.more.voiceQuality
        let session = model.uiState.session
        let speaker = OutputState(current: AudioOutput(id: OutputId.speaker, kind: .speaker, name: ""))
        let buds = OutputState(current: AudioOutput(id: "buds", kind: .bluetooth, name: "Buds"))

        let onSpeaker = try XCTUnwrap(voiceQualityUiState(
            local: controller.local, sheet: nil, session: session, output: speaker, onMobileData: true, serverName: ""
        ).settings)
        XCTAssertTrue(onSpeaker.warnSpeaker && onSpeaker.warnMobileData)
        let onBuds = try XCTUnwrap(voiceQualityUiState(
            local: controller.local, sheet: nil, session: session, output: buds, onMobileData: false, serverName: ""
        ).settings)
        XCTAssertFalse(onBuds.warnSpeaker || onBuds.warnMobileData)
    }

    func testTheChannelProfileIsSavedAndThePanelChangesWhatItSets() async throws {
        let model = await makeConnected()
        let controller = model.more.voiceQuality
        model.openChannelMenu(Mockup.lobby)
        model.openChannelAudio(Mockup.lobby)
        XCTAssertNil(model.uiState.connected?.sheet, "in place of the channel menu")
        await assertEventually { self.quality(model).channelAudio?.loaded == true }
        var sheet = try XCTUnwrap(quality(model).channelAudio)
        XCTAssertFalse(sheet.hasProfile)
        XCTAssertEqual(sheet.preset, .voice)
        XCTAssertEqual(sheet.channelName, "Lobby")

        controller.choosePreset(.music)
        controller.editChannelAudio { $0.bitrateKbps = 64 }
        sheet = try XCTUnwrap(quality(model).channelAudio)
        XCTAssertNil(sheet.preset, "changed after the preset: none is marked")
        controller.saveChannelAudio()
        await assertEventually { self.quality(model).channelAudio == nil }
        XCTAssertEqual(engine.channelAudioProfiles[Mockup.lobby], ChannelAudioProfile(musicQuality: true, lowLatency: nil, bitrateKbps: 64))

        // The user is in the Lobby: the panel shows the profile's values and changes them there.
        watch(model)
        controller.openPanel()
        await assertEventually { self.quality(model).panel?.quality.profileBitrate == true }
        let panel = try XCTUnwrap(quality(model).panel)
        XCTAssertTrue(panel.quality.profileMusic)
        XCTAssertFalse(panel.quality.profileLowLatency)
        XCTAssertEqual(panel.quality.bitrate.kbps, 64)
        XCTAssertEqual(panel.pingMs, 24)
        controller.dragPanelBitrate(32)
        controller.setLowLatency(true, panel: true)
        await assertEventually { self.engine.channelAudioProfiles[Mockup.lobby]?.bitrateKbps == 32 && self.engine.voiceQuality.lowLatency }
        XCTAssertEqual(engine.voiceQuality.bitrateKbps, 96, "the global cap stays")

        controller.close()
        model.openChannelAudio(Mockup.lobby)
        await assertEventually { self.quality(model).channelAudio?.hasProfile == true }
        controller.saveChannelAudio(remove: true)
        await assertEventually { self.engine.channelAudioProfiles[Mockup.lobby] == nil }
    }

    func testVoiceSettingsInThePanelOpensTheSettings() async throws {
        let model = await makeConnected()
        model.openVoice()
        watch(model)
        model.more.voiceQuality.openPanel()
        await assertEventually { self.quality(model).panel != nil }

        model.more.voiceQuality.openVoiceSettings()
        XCTAssertNil(quality(model).panel)
        XCTAssertEqual(model.connectedLocal.tab, .more)
        XCTAssertFalse(model.connectedLocal.voiceOpen)
        XCTAssertEqual(model.moreUiState?.page, .settings)
    }
}
