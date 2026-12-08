// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge

/// Lowest bitrate cap the sliders offer, in kbit/s (desktop FR-2.64).
let bitrateMinKbps: UInt32 = 16

/// Opus' own limit: the range while no server tells a lower maximum, and "Max" of a channel profile.
let bitrateOpusMaxKbps: UInt32 = 510

/// From this share of the server limit the bandwidth meter warns, as on the desktop.
let bandwidthWarningPermille: UInt32 = 800

/// The quick presets of "Audio for this channel", as on the desktop, except that "Music" caps
/// the bitrate at "Max" as mockup `23-channel-audio` shows, not at the desktop's 256 kbit/s.
enum ChannelAudioPreset: CaseIterable, Equatable {
    /// Everything follows the global settings.
    case voice
    case music
    case jam

    var profile: ChannelAudioProfile {
        switch self {
        case .voice: ChannelAudioProfile(musicQuality: nil, lowLatency: nil, bitrateKbps: nil)
        case .music: ChannelAudioProfile(musicQuality: true, lowLatency: nil, bitrateKbps: bitrateOpusMaxKbps)
        case .jam: ChannelAudioProfile(musicQuality: nil, lowLatency: true, bitrateKbps: nil)
        }
    }

    /// The preset `profile` equals, if any; the sheet marks it as chosen.
    static func of(_ profile: ChannelAudioProfile) -> ChannelAudioPreset? {
        allCases.first { $0.profile == profile }
    }
}

/// The voice quality sheets: the panel of the voice view and "Audio for this channel".
enum VoiceQualitySheet: Equatable {
    case panel
    case channelAudio(ChannelAudioSheet)
}

/// The profile of one channel. `saved` is what the phone keeps for it, nil when it has none;
/// `draft` the edited profile, nil until the user changed something.
struct ChannelAudioSheet: Equatable {
    let channelId: UInt32
    var loaded = false
    var saved: ChannelAudioProfile?
    var draft: ChannelAudioProfile?
    var busy = false

    /// What the sheet shows: the edited profile, else the saved one, else all following.
    var shown: ChannelAudioProfile { draft ?? saved ?? ChannelAudioPreset.voice.profile }
}

/// A dragged bitrate and whether it came from the panel (which may change the channel profile).
struct BitrateDrag: Equatable {
    /// Nil for "Max".
    let kbps: UInt32?
    let panel: Bool
}

struct VoiceQualityLocal: Equatable {
    /// Read whenever a screen that shows it opens and when the engine says it changed.
    var voice: VoiceSettings?
    /// The live figures, read every second while a screen shows them.
    var link: VoiceLink?
    /// The bitrate being dragged, until the engine has it.
    var bitrateDrag: BitrateDrag?
}

/// A bitrate slider from 16 kbit/s to `maxKbps`; `kbps` is at most `maxKbps`.
struct BitrateSlider: Equatable {
    let kbps: UInt32
    let maxKbps: UInt32
    let maxKnown: Bool

    /// The far right is "Max": the full maximum.
    var atMax: Bool { kbps >= maxKbps }

    /// Position on the track, 0 to 1.
    var fraction: Double {
        guard maxKbps > bitrateMinKbps else { return 1 }
        return Double(kbps - bitrateMinKbps) / Double(maxKbps - bitrateMinKbps)
    }

    /// The cap for a position on the track; nil at the far right ("Max").
    func cap(at fraction: Double) -> UInt32? {
        let span = Double(maxKbps - bitrateMinKbps)
        let kbps = bitrateMinKbps + UInt32((min(max(fraction, 0), 1) * span).rounded())
        return kbps < maxKbps ? kbps : nil
    }
}

/// The bitrate slider for a stored cap (nil is "Max") and the server's maximum.
func bitrateSlider(cap: UInt32?, serverMaxKbps: UInt32?) -> BitrateSlider {
    let maximum = max(serverMaxKbps ?? bitrateOpusMaxKbps, bitrateMinKbps)
    return BitrateSlider(kbps: min(cap ?? maximum, maximum), maxKbps: maximum, maxKnown: serverMaxKbps != nil)
}

/// Settings → Voice and the panel: the values and what they show.
struct VoiceQualityUi: Equatable {
    let noiseSuppression: NoiseSuppression
    let bitrate: BitrateSlider
    let musicQuality: Bool
    let lowLatency: Bool
    /// Which of the values the channel profile in effect sets; only the panel marks them.
    var profileBitrate = false
    var profileMusic = false
    var profileLowLatency = false
    /// Nil without voice on a server.
    let sendingNowKbps: UInt32?
    /// Low-latency mode is on while the voice plays on the phone's speaker.
    let warnSpeaker: Bool
    /// Low-latency mode is on while the phone is on mobile data.
    let warnMobileData: Bool
}

/// The voice quality panel of the voice view (mockup `24-voice-quality-panel`).
struct VoiceQualityPanelUi: Equatable {
    let quality: VoiceQualityUi
    let pingMs: UInt32?
    let lossPermille: UInt16?
    let serverName: String
    let bandwidthKbps: UInt32?
    let serverLimitKbps: UInt32?
    let bandwidthPermille: UInt32?
}

/// "Audio for this channel" (mockup `23-channel-audio`).
struct ChannelAudioUi: Equatable {
    let channelName: String
    let serverName: String
    let loaded: Bool
    let profile: ChannelAudioProfile
    let preset: ChannelAudioPreset?
    let global: VoiceQualitySettings?
    let serverLimitKbps: UInt32?
    /// "Remove profile" is offered for a channel that has one.
    let hasProfile: Bool
    let busy: Bool

    var lowLatency: Bool { profile.lowLatency ?? global?.lowLatency ?? false }
    var musicQuality: Bool { profile.musicQuality ?? global?.musicQuality ?? false }

    /// The cap the slider shows: the profile's, or the global one it follows ("Max" is 510).
    var bitrateKbps: UInt32 {
        profile.bitrateKbps ?? global.map { $0.bitrateKbps ?? bitrateOpusMaxKbps } ?? bitrateOpusMaxKbps
    }
}

struct VoiceQualityUiState: Equatable {
    /// Nil until the voice settings were read.
    var settings: VoiceQualityUi?
    /// The ping on the voice view's chip; nil until measured.
    var pingMs: UInt32?
    var panel: VoiceQualityPanelUi?
    var channelAudio: ChannelAudioUi?
}

/// The voice quality screens as values.
func voiceQualityUiState(
    local: VoiceQualityLocal,
    sheet: VoiceQualitySheet?,
    session: SessionState,
    output: OutputState,
    onMobileData: Bool,
    serverName: String
) -> VoiceQualityUiState {
    guard let voice = local.voice else { return VoiceQualityUiState(pingMs: local.link?.pingMs) }
    let link = session.showsServer ? local.link : nil
    func ui(_ values: VoiceQualitySettings, panel: Bool) -> VoiceQualityUi {
        let drag = local.bitrateDrag.flatMap { $0.panel == panel ? $0 : nil }
        let cap = drag.map { $0.kbps } ?? values.bitrateKbps
        let profile = panel ? voice.activeProfile?.profile : nil
        return VoiceQualityUi(
            noiseSuppression: voice.noiseSuppression,
            bitrate: bitrateSlider(cap: cap, serverMaxKbps: voice.bitrateMaxKbps),
            musicQuality: values.musicQuality || values.lowLatency,
            lowLatency: values.lowLatency,
            profileBitrate: profile?.bitrateKbps != nil,
            profileMusic: profile?.musicQuality != nil,
            profileLowLatency: profile?.lowLatency != nil,
            sendingNowKbps: voice.bitrateMaxKbps == nil ? nil : link?.sendBitrateKbps,
            warnSpeaker: values.lowLatency && output.current?.kind == .speaker,
            warnMobileData: values.lowLatency && onMobileData
        )
    }
    var state = VoiceQualityUiState(settings: ui(voice.quality, panel: false), pingMs: link?.pingMs)
    switch sheet {
    case .panel:
        state.panel = VoiceQualityPanelUi(
            quality: ui(voice.effectiveQuality, panel: true),
            pingMs: link?.pingMs,
            lossPermille: link?.lossPermille,
            serverName: serverName,
            bandwidthKbps: link?.bandwidthKbps,
            serverLimitKbps: link?.serverLimitKbps,
            bandwidthPermille: link?.bandwidthPermille
        )
    case .channelAudio(let sheet):
        let profile = sheet.shown
        state.channelAudio = ChannelAudioUi(
            channelName: session.server?.channels[sheet.channelId]?.name ?? "",
            serverName: serverName,
            loaded: sheet.loaded,
            profile: profile,
            preset: ChannelAudioPreset.of(profile),
            global: voice.quality,
            serverLimitKbps: link?.serverLimitKbps,
            hasProfile: sheet.saved != nil,
            busy: sheet.busy
        )
    case nil:
        break
    }
    return state
}
