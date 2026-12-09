// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

/// The noise suppression levels in the order of the sheet (mockup `22-noise-suppression`).
let noiseLevels: [NoiseSuppression] = [.light, .standard, .advanced, .off]

func noiseSuppressionText(_ level: NoiseSuppression) -> String {
    switch level {
    case .light: Strings.noiseLight
    case .standard: Strings.noiseStandard
    case .advanced: Strings.noiseAdvanced
    case .off: Strings.noiseOff
    }
}

private func noiseSuppressionSub(_ level: NoiseSuppression) -> String {
    switch level {
    case .light: Strings.noiseLightSub
    case .standard: Strings.noiseStandardSub
    case .advanced: Strings.noiseAdvancedSub
    case .off: Strings.noiseOffSub
    }
}

private func kbpsText(_ kbps: UInt32) -> String { Strings.qualityKbps(Int(kbps)) }

private func bitrateText(_ slider: BitrateSlider) -> String {
    slider.atMax ? Strings.qualityMax : kbpsText(slider.kbps)
}

private func pingText(_ pingMs: UInt32?) -> String {
    pingMs.map { Strings.qualityPingMs(Int($0)) } ?? Strings.qualityNone
}

/// One decimal of a percent: 13 ‰ is "1.3", 0 ‰ is "0".
private func permilleText(_ permille: UInt32) -> String {
    permille % 10 == 0 ? "\(permille / 10)" : "\(permille / 10).\(permille % 10)"
}

/// The divider line above a row, as the list rows draw it.
private struct TopLine: ViewModifier {
    let shown: Bool
    @Environment(\.mumcordTheme) private var theme

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if shown { Rectangle().fill(theme.colors.border).frame(height: 1) }
        }
    }
}

private extension View {
    func topLine(_ shown: Bool = true) -> some View { modifier(TopLine(shown: shown)) }
}

/// The noise suppression level (mockup `22-noise-suppression`): one line of what each level is
/// good for and what it costs. Picking one saves it and closes the sheet.
struct NoiseSuppressionSheet: View {
    let selected: NoiseSuppression
    let onSelect: (NoiseSuppression) -> Void
    let onDismiss: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        SheetOverlay(title: Strings.settingsNoiseSuppression, onDismiss: onDismiss) {
            MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
                ForEach(noiseLevels.indices, id: \.self) { index in
                    let level = noiseLevels[index]
                    NoiseLevelRow(level: level, selected: level == selected, divider: index > 0) { onSelect(level) }
                        .accessibilityIdentifier("settings-option-\(index)")
                }
            }
        }
    }
}

private struct NoiseLevelRow: View {
    let level: NoiseSuppression
    let selected: Bool
    let divider: Bool
    let action: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        Button(action: action) {
            HStack(spacing: MumcordSpace.s3) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: MumcordSpace.s2) {
                        LineText(noiseSuppressionText(level), style: .bodyStrong, color: colors.text)
                        if level == .standard {
                            LineText(Strings.noiseDefault, style: .small, color: colors.textMuted)
                        } else if level == .advanced {
                            BetaBadge()
                        }
                    }
                    ParagraphText(noiseSuppressionSub(level), style: .small, color: colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    MumcordIcon(icon: MumcordIcons.check, label: nil, tint: colors.accentText)
                }
            }
            .padding(.horizontal, MumcordSpace.s4)
            .padding(.vertical, MumcordSpace.s3)
            .frame(minHeight: MumcordSize.touchTargetIos)
            .topLine(divider)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The "Beta" pill of low-latency mode and the AI noise suppression.
struct BetaBadge: View {
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        LineText(Strings.qualityBeta, style: .captionStrong, color: theme.colors.accentText)
            .padding(.horizontal, MumcordSpace.s2)
            .padding(.vertical, 1)
            .overlay(Capsule().stroke(theme.colors.accentText, lineWidth: 1))
    }
}

/// The bitrate slider (desktop `BitrateSlider`): from 16 kbit/s to the highest bitrate the server
/// allows, the far right is "Max". `onChange` gets the new cap, nil for "Max", while it moves.
struct BitrateBlock: View {
    let slider: BitrateSlider
    let title: String
    let onChange: (UInt32?) -> Void
    let id: String
    var icon: MumcordIconData?
    var hint = false
    var sendingNowKbps: UInt32?
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let value = bitrateText(slider)
        VStack(alignment: .leading, spacing: MumcordSpace.s1) {
            HStack(spacing: MumcordSpace.s3) {
                if let icon {
                    MumcordIcon(icon: icon, label: nil, tint: colors.textSecondary).frame(width: 24)
                }
                LineText(title, style: .bodyStrong, color: colors.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LineText(value, style: .bodyStrong, color: colors.text)
            }
            MumcordSlider(value: slider.fraction, label: title, valueText: value) { onChange(slider.cap(at: $0)) }
                .padding(.horizontal, MumcordSpace.s1)
                .accessibilityIdentifier(id)
            HStack {
                LineText(kbpsText(bitrateMinKbps), style: .caption, color: colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LineText(Strings.qualityMax, style: .caption, color: colors.textMuted)
            }
            .accessibilityHidden(true)
            Group {
                if hint {
                    ParagraphText(
                        slider.maxKnown ? Strings.qualityBitrateMaxKnown(Int(slider.maxKbps)) : Strings.qualityBitrateMaxUnknown,
                        style: .small,
                        color: colors.textSecondary
                    )
                    .padding(.top, MumcordSpace.s1)
                }
                if let sendingNowKbps {
                    HStack {
                        LineText(Strings.qualitySendingNow, style: .body, color: colors.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        LineText(kbpsText(sendingNowKbps), style: .bodyStrong, color: colors.text, tabularNumbers: true)
                    }
                    .padding(.top, MumcordSpace.s1)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings-sending-now")
                }
            }
            .padding(.leading, icon == nil ? 0 : 24 + MumcordSpace.s3)
        }
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s3)
    }
}

/// A switch with a title, an optional "Beta" pill and a description that wraps.
struct QualitySwitchRow<Below: View>: View {
    let title: String
    let description: String
    let checked: Bool
    let onCheckedChange: (Bool) -> Void
    let id: String
    var icon: MumcordIconData?
    var beta = false
    var enabled = true
    var divider = true
    @ViewBuilder var below: () -> Below
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        HStack(alignment: .top, spacing: MumcordSpace.s3) {
            if let icon {
                MumcordIcon(icon: icon, label: nil, tint: colors.textSecondary)
                    .frame(width: 24)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: MumcordSpace.s2) {
                    LineText(title, style: .bodyStrong, color: colors.text)
                    if beta { BetaBadge() }
                }
                ParagraphText(description, style: .small, color: colors.textSecondary)
                below()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MumcordToggle(checked: checked, label: title, onCheckedChange: onCheckedChange)
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.5)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s3)
        .topLine(divider)
    }
}

extension QualitySwitchRow where Below == EmptyView {
    init(
        title: String,
        description: String,
        checked: Bool,
        onCheckedChange: @escaping (Bool) -> Void,
        id: String,
        icon: MumcordIconData? = nil,
        beta: Bool = false,
        enabled: Bool = true,
        divider: Bool = true
    ) {
        self.init(
            title: title,
            description: description,
            checked: checked,
            onCheckedChange: onCheckedChange,
            id: id,
            icon: icon,
            beta: beta,
            enabled: enabled,
            divider: divider,
            below: { EmptyView() }
        )
    }
}

/// The phone specifics of low-latency mode: headphones on the speaker, glitches on mobile data.
private struct LowLatencyWarnings: View {
    let ui: VoiceQualityUi
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        if ui.warnSpeaker {
            ParagraphText(Strings.qualityWarningSpeaker, style: .small, color: theme.colors.warning).padding(.top, MumcordSpace.s1)
        }
        if ui.warnMobileData {
            ParagraphText(Strings.qualityWarningMobileData, style: .small, color: theme.colors.warning).padding(.top, MumcordSpace.s1)
        }
    }
}

/// The voice quality rows of Settings → Voice (mockup `21-voice-quality`).
struct VoiceQualitySettingsRows: View {
    let ui: VoiceQualityUi
    let actions: VoiceQualityController

    var body: some View {
        BitrateBlock(
            slider: ui.bitrate,
            title: Strings.qualityBitrate,
            onChange: actions.dragBitrate,
            id: "settings-bitrate",
            icon: MumcordIcons.wifi,
            hint: true,
            sendingNowKbps: ui.sendingNowKbps
        )
        .topLine()
        QualitySwitchRow(
            title: Strings.qualityMusic,
            description: ui.lowLatency ? Strings.qualityMusicIncluded : Strings.qualityMusicSub,
            checked: ui.musicQuality,
            onCheckedChange: { actions.setMusicQuality($0) },
            id: "settings-music-quality",
            icon: MumcordIcons.headphones,
            enabled: !ui.lowLatency
        )
        QualitySwitchRow(
            title: Strings.qualityLowLatency,
            description: Strings.qualityLowLatencySub,
            checked: ui.lowLatency,
            onCheckedChange: { actions.setLowLatency($0) },
            id: "settings-low-latency",
            icon: MumcordIcons.send,
            beta: true
        ) { LowLatencyWarnings(ui: ui) }
    }
}

/// The connection chip at the top of the voice view: the ping, which opens the panel.
struct VoiceQualityChip: View {
    let pingMs: UInt32?
    let action: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let ping = pingText(pingMs)
        Button(action: action) {
            HStack(spacing: 6) {
                MumcordIcon(icon: MumcordIcons.wifi, label: nil, tint: colors.success, size: MumcordSize.iconSm)
                LineText(ping, style: .smallStrong, color: colors.success, tabularNumbers: true)
            }
            .padding(.horizontal, MumcordSpace.s3)
            .padding(.vertical, 6)
            .overlay(Capsule().stroke(colors.border, lineWidth: 1))
            .frame(minHeight: MumcordSize.touchTargetIos)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.qualityOpen(ping))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("voice-quality-chip")
    }
}

/// Draws the open voice quality sheet.
struct VoiceQualitySheetHost: View {
    let state: VoiceQualityUiState
    let actions: VoiceQualityController

    var body: some View {
        if let panel = state.panel {
            VoiceQualityPanel(panel: panel, actions: actions)
        } else if let channelAudio = state.channelAudio {
            ChannelAudioSheetView(ui: channelAudio, actions: actions)
        }
    }
}

/// The voice quality panel (mockup `24-voice-quality-panel`, desktop `ConnectionQuickPanel`): ping
/// and loss, the bitrate, what is sent right now, the two switches and the bandwidth against the
/// server limit. Values the channel profile in effect sets are changed in that profile and named so.
private struct VoiceQualityPanel: View {
    let panel: VoiceQualityPanelUi
    let actions: VoiceQualityController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let ui = panel.quality
        let loss = panel.lossPermille.map { Strings.qualityLossPercent(permilleText(UInt32($0))) } ?? Strings.qualityNone
        let status = Strings.qualityStatus(pingText(panel.pingMs), loss)
        SheetOverlay(title: Strings.qualityTitle, onDismiss: actions.close) {
            HStack(spacing: MumcordSpace.s2) {
                Circle().fill(colors.success).frame(width: 8, height: 8)
                LineText([status, panel.serverName].filter { !$0.isEmpty }.joined(separator: " · "), style: .small, color: colors.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voice-quality-panel")
            MumcordList(horizontalMargin: 0, background: colors.bgHover) {
                BitrateBlock(
                    slider: ui.bitrate,
                    title: ui.profileBitrate ? Strings.qualityChannelProfile(Strings.qualityBitrate) : Strings.qualityBitrate,
                    onChange: actions.dragPanelBitrate,
                    id: "voice-quality-bitrate",
                    sendingNowKbps: ui.sendingNowKbps
                )
                QualitySwitchRow(
                    title: ui.profileMusic ? Strings.qualityChannelProfile(Strings.qualityMusic) : Strings.qualityMusic,
                    description: ui.lowLatency ? Strings.qualityMusicIncluded : Strings.qualityPanelMusicSub,
                    checked: ui.musicQuality,
                    onCheckedChange: { actions.setMusicQuality($0, panel: true) },
                    id: "voice-quality-music",
                    enabled: !ui.lowLatency
                )
                QualitySwitchRow(
                    title: ui.profileLowLatency ? Strings.qualityChannelProfile(Strings.qualityLowLatency) : Strings.qualityLowLatency,
                    description: Strings.qualityPanelLowLatencySub,
                    checked: ui.lowLatency,
                    onCheckedChange: { actions.setLowLatency($0, panel: true) },
                    id: "voice-quality-low-latency",
                    beta: true
                ) { LowLatencyWarnings(ui: ui) }
                if let kbps = panel.bandwidthKbps {
                    BandwidthMeter(kbps: kbps, limitKbps: panel.serverLimitKbps, permille: panel.bandwidthPermille)
                }
            }
            Button(action: actions.openVoiceSettings) {
                HStack(spacing: MumcordSpace.s1) {
                    LineText(Strings.qualityVoiceSettings, style: .bodyStrong, color: colors.accentText)
                    MumcordIcon(icon: MumcordIcons.chevronRight, label: nil, tint: colors.accentText, size: MumcordSize.iconSm)
                }
                .frame(maxWidth: .infinity, minHeight: MumcordSize.touchTargetIos)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("voice-quality-settings")
        }
    }
}

/// "Estimated bandwidth incl. headers" against the server limit; amber from 80 %, red above it.
private struct BandwidthMeter: View {
    let kbps: UInt32
    let limitKbps: UInt32?
    let permille: UInt32?
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let value = limitKbps.map { Strings.qualityBandwidthOf(Int(kbps), Int($0)) } ?? Strings.qualityBandwidthNoLimit(Int(kbps))
        let share = permille.flatMap { permille in limitKbps.map { _ in permille } }
        VStack(alignment: .leading, spacing: MumcordSpace.s2) {
            LineText(Strings.qualityBandwidth, style: .body, color: colors.textSecondary)
            if let share {
                let fill = share > 1000 ? colors.danger : share >= bandwidthWarningPermille ? colors.warning : colors.success
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(colors.border)
                        Capsule().fill(fill).frame(width: proxy.size.width * CGFloat(min(share, 1000)) / 1000)
                    }
                }
                .frame(height: 8)
            }
            HStack {
                if let share {
                    LineText(Strings.qualityBandwidthShare(Int((share + 5) / 10)), style: .small, color: colors.textSecondary)
                }
                Spacer(minLength: 0)
                LineText(value, style: .smallStrong, color: colors.text, tabularNumbers: true)
            }
        }
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s3)
        .topLine()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.qualityBandwidth)
        .accessibilityValue(share.map { "\(value), \(Strings.qualityBandwidthShare(Int(($0 + 5) / 10)))" } ?? value)
    }
}

/// "Audio for this channel" (mockup `23-channel-audio`, desktop `ChannelAudioDialog`): presets,
/// Music quality, low-latency mode and the bitrate cap, each of which can follow the global
/// setting. Saved on this phone only; applies whenever the user is in the channel.
private struct ChannelAudioSheetView: View {
    let ui: ChannelAudioUi
    let actions: VoiceQualityController
    @Environment(\.mumcordTheme) private var theme

    private func onOff(_ on: Bool?) -> String { on == true ? Strings.channelAudioOn : Strings.channelAudioOff }

    var body: some View {
        let colors = theme.colors
        SheetOverlay(title: Strings.channelAudioTitle, onDismiss: actions.close) {
            HStack(spacing: MumcordSpace.s2) {
                MumcordIcon(icon: MumcordIcons.hash, label: nil, tint: colors.textMuted, size: MumcordSize.iconSm)
                LineText([ui.channelName, ui.serverName].filter { !$0.isEmpty }.joined(separator: " · "), style: .body, color: colors.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("channel-audio")
            HStack(spacing: MumcordSpace.s2) {
                ForEach(ChannelAudioPreset.allCases, id: \.self) { preset in
                    PresetCard(preset: preset, selected: ui.preset == preset) { actions.choosePreset(preset) }
                }
            }
            MumcordList(horizontalMargin: 0, background: colors.bgHover) {
                QualitySwitchRow(
                    title: Strings.qualityMusic,
                    description: ui.lowLatency ? Strings.qualityMusicIncluded : Strings.channelAudioMusicSub,
                    checked: ui.musicQuality || ui.lowLatency,
                    onCheckedChange: { on in actions.editChannelAudio { $0.musicQuality = on } },
                    id: "channel-audio-music",
                    enabled: !ui.lowLatency,
                    divider: false
                ) {
                    if !ui.lowLatency {
                        FollowLine(follows: ui.profile.musicQuality == nil, global: onOff(ui.global?.musicQuality)) {
                            actions.editChannelAudio { $0.musicQuality = nil }
                        }
                    }
                }
                QualitySwitchRow(
                    title: Strings.qualityLowLatency,
                    description: Strings.channelAudioLowLatencySub,
                    checked: ui.lowLatency,
                    onCheckedChange: { on in actions.editChannelAudio { $0.lowLatency = on } },
                    id: "channel-audio-low-latency",
                    beta: true
                ) {
                    FollowLine(follows: ui.profile.lowLatency == nil, global: onOff(ui.global?.lowLatency)) {
                        actions.editChannelAudio { $0.lowLatency = nil }
                    }
                }
                ChannelBitrate(ui: ui, actions: actions)
            }
            ParagraphText(Strings.channelAudioNote, style: .small, color: colors.textSecondary)
            HStack(spacing: MumcordSpace.s3) {
                if ui.hasProfile {
                    MumcordButton(text: Strings.channelAudioRemove, style: .ghost) { actions.saveChannelAudio(remove: true) }
                        .disabled(ui.busy)
                        .accessibilityIdentifier("channel-audio-remove")
                }
                MumcordButton(text: Strings.channelAudioSave, fullWidth: true) { actions.saveChannelAudio() }
                    .disabled(!ui.loaded || ui.busy)
                    .accessibilityIdentifier("channel-audio-save")
            }
        }
    }
}

private struct PresetCard: View {
    let preset: ChannelAudioPreset
    let selected: Bool
    let action: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let (name, hint): (String, String) = switch preset {
        case .voice: (Strings.channelAudioPresetVoice, Strings.channelAudioPresetVoiceSub)
        case .music: (Strings.channelAudioPresetMusic, Strings.channelAudioPresetMusicSub(Int(musicPresetKbps)))
        case .jam: (Strings.channelAudioPresetJam, Strings.channelAudioPresetJamSub)
        }
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                LineText(name, style: .bodyStrong, color: colors.text)
                ParagraphText(hint, style: .small, color: colors.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MumcordSpace.s3)
            .background(colors.bgHover, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected ? colors.accent : colors.border, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("channel-audio-preset-\(preset)")
    }
}

/// "Follows global setting (off)" while a value follows it, otherwise the way back to it.
private struct FollowLine: View {
    let follows: Bool
    let global: String
    let onFollow: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        if follows {
            HStack(spacing: MumcordSpace.s2) {
                MumcordIcon(icon: MumcordIcons.check, label: nil, tint: colors.textSecondary, size: MumcordSize.iconSm)
                ParagraphText(Strings.channelAudioFollows(global), style: .small, color: colors.textSecondary)
            }
            .padding(.top, MumcordSpace.s1)
        } else {
            Button(action: onFollow) {
                ParagraphText(Strings.channelAudioFollow(global), style: .smallStrong, color: colors.accentText)
                    .frame(minHeight: MumcordSize.touchVisual, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ChannelBitrate: View {
    let ui: ChannelAudioUi
    let actions: VoiceQualityController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let slider = BitrateSlider(kbps: ui.bitrateKbps, maxKbps: bitrateOpusMaxKbps, maxKnown: true)
        let value = bitrateText(slider)
        let global = ui.global.map { $0.bitrateKbps.map(kbpsText) ?? Strings.qualityMax } ?? Strings.qualityNone
        VStack(alignment: .leading, spacing: MumcordSpace.s1) {
            HStack {
                LineText(Strings.channelAudioBitrate, style: .bodyStrong, color: colors.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LineText(value, style: .bodyStrong, color: colors.text)
            }
            MumcordSlider(value: slider.fraction, label: Strings.channelAudioBitrate, valueText: value) { fraction in
                let kbps = slider.cap(at: fraction) ?? bitrateOpusMaxKbps
                actions.editChannelAudio { $0.bitrateKbps = kbps }
            }
            .padding(.horizontal, MumcordSpace.s1)
            .accessibilityIdentifier("channel-audio-bitrate")
            HStack {
                LineText(kbpsText(bitrateMinKbps), style: .caption, color: colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LineText(
                    ui.serverLimitKbps.map { Strings.channelAudioServerLimit(Int($0)) } ?? Strings.channelAudioNoServerLimit,
                    style: .caption,
                    color: colors.textMuted
                )
            }
            .accessibilityHidden(true)
            FollowLine(follows: ui.profile.bitrateKbps == nil, global: global) {
                actions.editChannelAudio { $0.bitrateKbps = nil }
            }
        }
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s3)
        .topLine()
    }
}
