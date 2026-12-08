// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import Observation

/// Voice quality (mobile issues #48, #49): the noise suppression level, the bitrate, Music
/// quality and low-latency mode of Settings → Voice and of the voice quality panel, and the audio
/// profile of a channel. Every change is saved at once; a failure is shown like a refusal.
///
/// The values and the live figures are read only while a screen shows them: the settings and
/// the voice view with its ping chip run `watch()` while they are on screen.
@MainActor
@Observable
final class VoiceQualityController {
    /// How often the live figures are read while a screen shows them.
    static let linkInterval = Duration.seconds(1)
    /// At most one bitrate change per this time while the slider is dragged, as on the desktop.
    static let bitrateThrottle = Duration.milliseconds(100)

    private(set) var local = VoiceQualityLocal()
    /// The open sheet; apart from `local`, whose live figures change every second, so that only
    /// the sheet's own view follows those.
    private(set) var sheet: VoiceQualitySheet?

    /// Opens Settings → Voice: "Voice settings" in the panel. Set by the app model.
    @ObservationIgnored var onOpenVoiceSettings: () -> Void = {}

    @ObservationIgnored private let store: SessionStore
    /// The screens that watch now; the figures are read while there is one.
    @ObservationIgnored private var watchers = 0
    /// Sends the dragged bitrate; at most one runs.
    @ObservationIgnored private var bitrateSender: Task<Void, Never>?

    init(store: SessionStore) {
        self.store = store
        let states = store.states()
        Task { [weak self] in
            var shown = false
            for await state in states {
                guard let self else { return }
                guard state.showsServer != shown else { continue }
                shown = state.showsServer
                if !shown { self.local.link = nil; self.sheet = nil }
            }
        }
    }

    /// Runs while a screen shows the values (SwiftUI's `.task`): reads them, again whenever the
    /// engine says they changed, and the live figures every second while connected.
    func watch() async {
        watchers += 1
        defer { watchers -= 1 }
        await reload()
        var changes = store.state.voiceSettingsChanges
        while !Task.isCancelled {
            let state = store.state
            if state.voiceSettingsChanges != changes {
                changes = state.voiceSettingsChanges
                await reload()
            }
            if state.showsServer {
                let link = await store.voiceLink()
                if !Task.isCancelled { local.link = link }
            }
            try? await Task.sleep(for: Self.linkInterval)
        }
    }

    func setNoiseSuppression(_ level: NoiseSuppression) {
        save({ $0.noiseSuppression = level }) { store in await store.setNoiseSuppression(level) }
    }

    /// Settings → Voice: a new cap, nil for "Max"; applied while the slider moves.
    func dragBitrate(_ kbps: UInt32?) { drag(BitrateDrag(kbps: kbps, panel: false)) }

    /// The panel's slider: the channel profile in effect has it, if it sets the bitrate.
    func dragPanelBitrate(_ kbps: UInt32?) { drag(BitrateDrag(kbps: kbps, panel: true)) }

    func setMusicQuality(_ on: Bool, panel: Bool = false) {
        change(.musicQuality(on: on), panel: panel) { $0.musicQuality = on }
    }

    func setLowLatency(_ on: Bool, panel: Bool = false) {
        change(.lowLatency(on: on), panel: panel) { $0.lowLatency = on }
    }

    func openPanel() { sheet = .panel }

    /// "Voice settings" in the panel.
    func openVoiceSettings() {
        close()
        onOpenVoiceSettings()
    }

    /// "Audio for this channel" from the channel menu.
    func openChannelAudio(_ channelId: UInt32) {
        sheet = .channelAudio(ChannelAudioSheet(channelId: channelId))
        Task {
            if local.voice == nil { await reload() }
            if local.link == nil, store.state.showsServer { local.link = await store.voiceLink() }
            switch await store.channelAudioProfile(channelId) {
            case .ok(let saved):
                updateChannelAudio(channelId) { $0.loaded = true; $0.saved = saved }
            case .failed:
                close()
                store.reportFailure()
            }
        }
    }

    func choosePreset(_ preset: ChannelAudioPreset) { editChannelAudio { $0 = preset.profile } }

    func editChannelAudio(_ change: (inout ChannelAudioProfile) -> Void) {
        guard case .channelAudio(var open) = sheet else { return }
        var profile = open.shown
        change(&profile)
        open.draft = profile
        sheet = .channelAudio(open)
    }

    /// "Save": the shown profile; "Remove profile": none. Both close the sheet.
    func saveChannelAudio(remove: Bool = false) {
        guard case .channelAudio(let open) = sheet else { return }
        let profile = remove ? nil : open.shown
        updateChannelAudio(open.channelId) { $0.busy = true }
        Task {
            switch await store.setChannelAudioProfile(open.channelId, profile) {
            case .ok:
                close()
                await reload()
            case .failed:
                updateChannelAudio(open.channelId) { $0.busy = false }
                store.reportFailure()
            }
        }
    }

    func close() { sheet = nil }

    private func updateChannelAudio(_ channelId: UInt32, _ change: (inout ChannelAudioSheet) -> Void) {
        guard case .channelAudio(var open) = sheet, open.channelId == channelId else { return }
        change(&open)
        sheet = .channelAudio(open)
    }

    /// The slider sends its newest value, at most every `bitrateThrottle`: values dragged while
    /// one is being saved only leave the last one behind.
    private func drag(_ drag: BitrateDrag) {
        local.bitrateDrag = drag
        guard bitrateSender == nil else { return }
        bitrateSender = Task {
            while let drag = local.bitrateDrag {
                let change = VoiceQualityChange.bitrate(kbps: drag.kbps)
                let outcome = drag.panel ? await store.adjustVoiceQuality(change) : await store.setVoiceQuality(change)
                if case .failed = outcome { store.reportFailure() }
                await reload()
                // The drag ends once the engine has its last value.
                if local.bitrateDrag == drag {
                    local.bitrateDrag = nil
                    break
                }
                try? await Task.sleep(for: Self.bitrateThrottle)
            }
            bitrateSender = nil
        }
    }

    /// A switch: shown at once, saved, and read back. From the panel a value the channel profile
    /// sets changes in the profile, which only the engine's answer shows.
    private func change(
        _ change: VoiceQualityChange,
        panel: Bool,
        shown: @escaping (inout VoiceQualitySettings) -> Void
    ) {
        save({ voice in if !panel { shown(&voice.quality) } }) { store in
            panel ? await store.adjustVoiceQuality(change) : await store.setVoiceQuality(change)
        }
    }

    private func save(
        _ shown: (inout VoiceSettings) -> Void,
        _ command: @escaping @Sendable (SessionStore) async -> Outcome<Void>
    ) {
        if var voice = local.voice {
            shown(&voice)
            local.voice = voice
        }
        Task { [store] in
            if case .failed = await command(store) { store.reportFailure() }
            await reload()
        }
    }

    private func reload() async {
        guard let voice = await store.voiceSettings() else { return store.reportFailure() }
        local.voice = voice
    }
}
