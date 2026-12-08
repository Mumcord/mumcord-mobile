// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.design.components.MumcordButton
import app.mumcord.mobile.design.components.MumcordButtonStyle
import app.mumcord.mobile.design.components.MumcordIcon
import app.mumcord.mobile.design.components.MumcordList
import app.mumcord.mobile.design.components.MumcordNote
import app.mumcord.mobile.design.components.MumcordSlider
import app.mumcord.mobile.design.components.MumcordToggle
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordSize
import app.mumcord.mobile.design.tokens.MumcordSpace
import app.mumcord.mobile.ui.common.SheetOverlay

const val SETTINGS_BITRATE_TEST_TAG = "settings-bitrate"
const val SETTINGS_MUSIC_TEST_TAG = "settings-music-quality"
const val SETTINGS_LOW_LATENCY_TEST_TAG = "settings-low-latency"
const val SETTINGS_SENDING_NOW_TEST_TAG = "settings-sending-now"
const val VOICE_QUALITY_CHIP_TEST_TAG = "voice-quality-chip"
const val VOICE_QUALITY_PANEL_TEST_TAG = "voice-quality-panel"
const val VOICE_QUALITY_BITRATE_TEST_TAG = "voice-quality-bitrate"
const val VOICE_QUALITY_MUSIC_TEST_TAG = "voice-quality-music"
const val VOICE_QUALITY_LOW_LATENCY_TEST_TAG = "voice-quality-low-latency"
const val VOICE_QUALITY_SETTINGS_TEST_TAG = "voice-quality-settings"
const val CHANNEL_MENU_AUDIO_TEST_TAG = "channel-menu-audio"
const val CHANNEL_AUDIO_SHEET_TEST_TAG = "channel-audio"
const val CHANNEL_AUDIO_PRESET_TEST_TAG_PREFIX = "channel-audio-preset-"
const val CHANNEL_AUDIO_MUSIC_TEST_TAG = "channel-audio-music"
const val CHANNEL_AUDIO_LOW_LATENCY_TEST_TAG = "channel-audio-low-latency"
const val CHANNEL_AUDIO_BITRATE_TEST_TAG = "channel-audio-bitrate"
const val CHANNEL_AUDIO_SAVE_TEST_TAG = "channel-audio-save"
const val CHANNEL_AUDIO_REMOVE_TEST_TAG = "channel-audio-remove"

/** The noise suppression levels in the order of the sheet (mockup `22-noise-suppression`). */
val NOISE_LEVELS = listOf(NoiseSuppression.LIGHT, NoiseSuppression.STANDARD, NoiseSuppression.ADVANCED, NoiseSuppression.OFF)

@Composable
fun noiseSuppressionText(level: NoiseSuppression): String = stringResource(
    when (level) {
        NoiseSuppression.LIGHT -> R.string.noise_light
        NoiseSuppression.STANDARD -> R.string.noise_standard
        NoiseSuppression.ADVANCED -> R.string.noise_advanced
        NoiseSuppression.OFF -> R.string.noise_off
    },
)

@Composable
private fun noiseSuppressionSub(level: NoiseSuppression): String = stringResource(
    when (level) {
        NoiseSuppression.LIGHT -> R.string.noise_light_sub
        NoiseSuppression.STANDARD -> R.string.noise_standard_sub
        NoiseSuppression.ADVANCED -> R.string.noise_advanced_sub
        NoiseSuppression.OFF -> R.string.noise_off_sub
    },
)

@Composable
private fun kbpsText(kbps: UInt): String = stringResource(R.string.quality_kbps, kbps.toInt())

@Composable
private fun bitrateText(slider: BitrateSlider): String =
    if (slider.atMax) stringResource(R.string.quality_max) else kbpsText(slider.kbps)

/**
 * The noise suppression level (mockup `22-noise-suppression`): one line of what each level is
 * good for and what it costs. Picking one saves it and closes the sheet.
 */
@Composable
fun NoiseSuppressionSheet(
    selected: NoiseSuppression,
    onSelect: (NoiseSuppression) -> Unit,
    onDismiss: () -> Unit,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    SheetOverlay(stringResource(R.string.settings_noise_suppression), onDismiss, topInsets, bottomInsets) {
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover, modifier = Modifier.selectableGroup()) {
            NOISE_LEVELS.forEachIndexed { index, level ->
                NoiseLevelRow(level, level == selected, divider = index > 0, onClick = { onSelect(level) }, index)
            }
        }
    }
}

@Composable
private fun NoiseLevelRow(level: NoiseSuppression, selected: Boolean, divider: Boolean, onClick: () -> Unit, index: Int) {
    val colors = MumcordTheme.colors
    Row(
        horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .then(if (divider) Modifier.drawTopLine(colors.border) else Modifier)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .semantics(mergeDescendants = true) {}
            .padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s3)
            .testTag(settingsOptionTestTag(index)),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2), verticalAlignment = Alignment.CenterVertically) {
                BasicText(noiseSuppressionText(level), style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
                when (level) {
                    NoiseSuppression.STANDARD -> BasicText(
                        stringResource(R.string.noise_default),
                        style = MumcordTheme.typography.small.copy(color = colors.textMuted),
                    )
                    NoiseSuppression.ADVANCED -> BetaBadge()
                    else -> Unit
                }
            }
            BasicText(noiseSuppressionSub(level), style = MumcordTheme.typography.small.copy(color = colors.textSecondary))
        }
        if (selected) MumcordIcon(MumcordIcons.Check, contentDescription = null, tint = colors.accentText)
    }
}

/** The "Beta" pill of low-latency mode and the AI noise suppression. */
@Composable
fun BetaBadge() {
    val colors = MumcordTheme.colors
    BasicText(
        stringResource(R.string.quality_beta),
        style = MumcordTheme.typography.caption.copy(color = colors.accentText, fontWeight = FontWeight.SemiBold),
        modifier = Modifier
            .border(1.dp, colors.accentText, CircleShape)
            .padding(horizontal = MumcordSpace.s2, vertical = 1.dp),
    )
}

/** The divider line above a row, as the list rows draw it. */
private fun Modifier.drawTopLine(color: Color): Modifier = drawBehind {
    val y = 0.5.dp.toPx()
    drawLine(color, Offset(0f, y), Offset(size.width, y), strokeWidth = 1.dp.toPx())
}

/**
 * The bitrate slider (desktop `BitrateSlider`): from 16 kbit/s to the highest bitrate the server
 * allows, the far right is "Max". [onChange] gets the new cap, null for "Max", while the slider
 * moves.
 */
@Composable
fun BitrateBlock(
    slider: BitrateSlider,
    title: String,
    onChange: (UInt?) -> Unit,
    testTag: String,
    icon: ImageVector? = null,
    hint: Boolean = false,
    sendingNowKbps: UInt? = null,
) {
    val colors = MumcordTheme.colors
    val value = bitrateText(slider)
    Column(Modifier.fillMaxWidth().padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s3)) {
        Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) {
                Box(contentAlignment = Alignment.Center, modifier = Modifier.width(24.dp)) {
                    MumcordIcon(icon, contentDescription = null, tint = colors.textSecondary)
                }
            }
            BasicText(title, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text), modifier = Modifier.weight(1f))
            BasicText(value, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
        }
        MumcordSlider(
            value = slider.fraction,
            onValueChange = { onChange(slider.capAt(it)) },
            contentDescription = title,
            stateDescription = value,
            modifier = Modifier.padding(horizontal = MumcordSpace.s1).testTag(testTag),
        )
        Row {
            BasicText(kbpsText(BITRATE_MIN_KBPS), style = MumcordTheme.typography.caption.copy(color = colors.textMuted), modifier = Modifier.weight(1f))
            BasicText(stringResource(R.string.quality_max), style = MumcordTheme.typography.caption.copy(color = colors.textMuted))
        }
        val indent = if (icon != null) Modifier.padding(start = 24.dp + MumcordSpace.s3) else Modifier
        if (hint) {
            BasicText(
                if (slider.maxKnown) {
                    stringResource(R.string.quality_bitrate_max_known, slider.maxKbps.toInt())
                } else {
                    stringResource(R.string.quality_bitrate_max_unknown)
                },
                style = MumcordTheme.typography.small.copy(color = colors.textSecondary),
                modifier = indent.padding(top = MumcordSpace.s2),
            )
        }
        if (sendingNowKbps != null) {
            Row(indent.padding(top = MumcordSpace.s2).semantics(mergeDescendants = true) {}.testTag(SETTINGS_SENDING_NOW_TEST_TAG)) {
                BasicText(
                    stringResource(R.string.quality_sending_now),
                    style = MumcordTheme.typography.body.copy(color = colors.textSecondary),
                    modifier = Modifier.weight(1f),
                )
                BasicText(kbpsText(sendingNowKbps), style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
            }
        }
    }
}

/** A switch with a title, an optional "Beta" pill and a description that wraps. */
@Composable
fun QualitySwitchRow(
    title: String,
    description: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    testTag: String,
    icon: ImageVector? = null,
    beta: Boolean = false,
    enabled: Boolean = true,
    divider: Boolean = true,
    below: @Composable ColumnScope.() -> Unit = {},
) {
    val colors = MumcordTheme.colors
    Row(
        horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3),
        modifier = Modifier
            .fillMaxWidth()
            .then(if (divider) Modifier.drawTopLine(colors.border) else Modifier)
            .padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s3),
    ) {
        if (icon != null) {
            Box(contentAlignment = Alignment.Center, modifier = Modifier.width(24.dp).padding(top = 2.dp)) {
                MumcordIcon(icon, contentDescription = null, tint = colors.textSecondary)
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2), verticalAlignment = Alignment.CenterVertically) {
                BasicText(title, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
                if (beta) BetaBadge()
            }
            BasicText(description, style = MumcordTheme.typography.small.copy(color = colors.textSecondary))
            below()
        }
        MumcordToggle(
            checked = checked,
            onCheckedChange = { if (enabled) onCheckedChange(it) },
            contentDescription = title,
            modifier = Modifier.alpha(if (enabled) 1f else DISABLED_ALPHA).testTag(testTag),
        )
    }
}

/** A warning line under low-latency mode. */
@Composable
private fun WarningLine(text: String) {
    BasicText(text, style = MumcordTheme.typography.small.copy(color = MumcordTheme.colors.warning), modifier = Modifier.padding(top = MumcordSpace.s1))
}

/** The phone specifics of low-latency mode: headphones on the speaker, glitches on mobile data. */
@Composable
private fun ColumnScope.LowLatencyWarnings(ui: VoiceQualityUi) {
    if (ui.warnSpeaker) WarningLine(stringResource(R.string.quality_warning_speaker))
    if (ui.warnMobileData) WarningLine(stringResource(R.string.quality_warning_mobile_data))
}

/** The voice quality rows of Settings → Voice (mockup `21-voice-quality`). */
@Composable
fun VoiceQualitySettingsRows(ui: VoiceQualityUi, actions: VoiceQualityController) {
    Box(Modifier.drawTopLine(MumcordTheme.colors.border)) {
        BitrateBlock(
            slider = ui.bitrate,
            title = stringResource(R.string.quality_bitrate),
            onChange = actions::dragBitrate,
            testTag = SETTINGS_BITRATE_TEST_TAG,
            icon = MumcordIcons.Wifi,
            hint = true,
            sendingNowKbps = ui.sendingNowKbps,
        )
    }
    QualitySwitchRow(
        title = stringResource(R.string.quality_music),
        description = stringResource(if (ui.lowLatency) R.string.quality_music_included else R.string.quality_music_sub),
        checked = ui.musicQuality,
        onCheckedChange = { actions.setMusicQuality(it) },
        enabled = !ui.lowLatency,
        icon = MumcordIcons.Headphones,
        testTag = SETTINGS_MUSIC_TEST_TAG,
    )
    QualitySwitchRow(
        title = stringResource(R.string.quality_low_latency),
        description = stringResource(R.string.quality_low_latency_sub),
        checked = ui.lowLatency,
        onCheckedChange = { actions.setLowLatency(it) },
        icon = MumcordIcons.Send,
        beta = true,
        testTag = SETTINGS_LOW_LATENCY_TEST_TAG,
    ) { LowLatencyWarnings(ui) }
}

/** The connection chip at the top of the voice view: the ping, which opens the panel. */
@Composable
fun VoiceQualityChip(pingMs: UInt?, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MumcordTheme.colors
    val ping = pingMs?.let { stringResource(R.string.quality_ping_ms, it.toInt()) } ?: stringResource(R.string.quality_none)
    val label = stringResource(R.string.quality_open, ping)
    Row(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .defaultMinSize(minHeight = MumcordSize.touchTargetAndroid)
            .clip(CircleShape)
            .clickable(role = Role.Button, onClickLabel = label, onClick = onClick)
            .semantics(mergeDescendants = true) { contentDescription = label }
            .padding(vertical = MumcordSpace.s1)
            .border(1.dp, colors.border, CircleShape)
            .padding(horizontal = MumcordSpace.s3, vertical = 6.dp)
            .testTag(VOICE_QUALITY_CHIP_TEST_TAG),
    ) {
        MumcordIcon(MumcordIcons.Wifi, contentDescription = null, tint = colors.success, size = MumcordSize.iconSm)
        BasicText(ping, style = MumcordTheme.typography.smallStrong.copy(color = colors.success))
    }
}

/** Draws the open voice quality sheet. */
@Composable
fun VoiceQualitySheetHost(
    state: VoiceQualityUiState,
    actions: VoiceQualityController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    state.panel?.let { VoiceQualityPanel(it, actions, topInsets, bottomInsets) }
    state.channelAudio?.let { ChannelAudioSheet(it, actions, topInsets, bottomInsets) }
}

/**
 * The voice quality panel (mockup `24-voice-quality-panel`, desktop `ConnectionQuickPanel`): ping
 * and loss, the bitrate, what is sent right now, the two switches and the bandwidth against the
 * server limit. Values the channel profile in effect sets are changed in that profile and named
 * so.
 */
@Composable
private fun VoiceQualityPanel(panel: VoiceQualityPanelUi, actions: VoiceQualityController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    val colors = MumcordTheme.colors
    val ui = panel.quality
    val title = stringResource(R.string.quality_title)
    SheetOverlay(title, actions::close, topInsets, bottomInsets) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.semantics(mergeDescendants = true) {}.testTag(VOICE_QUALITY_PANEL_TEST_TAG),
        ) {
            Box(Modifier.width(8.dp).height(8.dp).background(colors.success, CircleShape))
            val ping = panel.pingMs?.let { stringResource(R.string.quality_ping_ms, it.toInt()) } ?: stringResource(R.string.quality_none)
            val loss = panel.lossPermille?.let { stringResource(R.string.quality_loss_percent, permilleText(it.toUInt())) }
                ?: stringResource(R.string.quality_none)
            val status = stringResource(R.string.quality_status, ping, loss)
            BasicText(
                listOf(status, panel.serverName).filter { it.isNotEmpty() }.joinToString(" · "),
                style = MumcordTheme.typography.small.copy(color = colors.textSecondary),
            )
        }
        MumcordList(horizontalMargin = 0.dp, background = colors.bgHover) {
            val bitrateTitle = stringResource(R.string.quality_bitrate)
            BitrateBlock(
                slider = ui.bitrate,
                title = if (ui.profileBitrate) stringResource(R.string.quality_channel_profile, bitrateTitle) else bitrateTitle,
                onChange = actions::dragPanelBitrate,
                testTag = VOICE_QUALITY_BITRATE_TEST_TAG,
                sendingNowKbps = ui.sendingNowKbps,
            )
            val music = stringResource(R.string.quality_music)
            QualitySwitchRow(
                title = if (ui.profileMusic) stringResource(R.string.quality_channel_profile, music) else music,
                description = stringResource(if (ui.lowLatency) R.string.quality_music_included else R.string.quality_panel_music_sub),
                checked = ui.musicQuality,
                onCheckedChange = { actions.setMusicQuality(it, panel = true) },
                enabled = !ui.lowLatency,
                testTag = VOICE_QUALITY_MUSIC_TEST_TAG,
            )
            val lowLatency = stringResource(R.string.quality_low_latency)
            QualitySwitchRow(
                title = if (ui.profileLowLatency) stringResource(R.string.quality_channel_profile, lowLatency) else lowLatency,
                description = stringResource(R.string.quality_panel_low_latency_sub),
                checked = ui.lowLatency,
                onCheckedChange = { actions.setLowLatency(it, panel = true) },
                beta = true,
                testTag = VOICE_QUALITY_LOW_LATENCY_TEST_TAG,
            ) { LowLatencyWarnings(ui) }
            panel.bandwidthKbps?.let { BandwidthMeter(it, panel.serverLimitKbps, panel.bandwidthPermille) }
        }
        Row(
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .fillMaxWidth()
                .defaultMinSize(minHeight = MumcordSize.touchTargetAndroid)
                .clickable(role = Role.Button, onClick = actions::openVoiceSettings)
                .testTag(VOICE_QUALITY_SETTINGS_TEST_TAG),
        ) {
            BasicText(stringResource(R.string.quality_voice_settings), style = MumcordTheme.typography.bodyStrong.copy(color = colors.accentText))
            MumcordIcon(MumcordIcons.ChevronRight, contentDescription = null, tint = colors.accentText, size = MumcordSize.iconSm)
        }
    }
}

/** One decimal of a percent: 13 ‰ is "1.3", 0 ‰ is "0". */
private fun permilleText(permille: UInt): String =
    if (permille % 10u == 0u) (permille / 10u).toString() else "${permille / 10u}.${permille % 10u}"

/** "Estimated bandwidth incl. headers" against the server limit; amber from 80 %, red above it. */
@Composable
private fun BandwidthMeter(kbps: UInt, limitKbps: UInt?, permille: UInt?) {
    val colors = MumcordTheme.colors
    val label = stringResource(R.string.quality_bandwidth)
    val value = if (limitKbps != null) {
        stringResource(R.string.quality_bandwidth_of, kbps.toInt(), limitKbps.toInt())
    } else {
        stringResource(R.string.quality_bandwidth_no_limit, kbps.toInt())
    }
    Column(
        verticalArrangement = Arrangement.spacedBy(MumcordSpace.s2),
        modifier = Modifier
            .fillMaxWidth()
            .drawTopLine(colors.border)
            .padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s3)
            .semantics(mergeDescendants = true) {
                contentDescription = label
                stateDescription = value
                if (permille != null) progressBarRangeInfo = ProgressBarRangeInfo(permille.toFloat().coerceAtMost(1000f), 0f..1000f)
            },
    ) {
        BasicText(label, style = MumcordTheme.typography.body.copy(color = colors.textSecondary))
        if (permille != null && limitKbps != null) {
            val fill = when {
                permille > 1000u -> colors.danger
                permille >= BANDWIDTH_WARNING_PERMILLE -> colors.warning
                else -> colors.success
            }
            Box(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(colors.border)) {
                Box(Modifier.fillMaxWidth(permille.toFloat().coerceAtMost(1000f) / 1000f).height(8.dp).background(fill, CircleShape))
            }
        }
        Row {
            if (permille != null && limitKbps != null) {
                BasicText(
                    stringResource(R.string.quality_bandwidth_share, ((permille + 5u) / 10u).toInt()),
                    style = MumcordTheme.typography.small.copy(color = colors.textSecondary),
                    modifier = Modifier.weight(1f),
                )
            } else {
                Box(Modifier.weight(1f))
            }
            BasicText(value, style = MumcordTheme.typography.smallStrong.copy(color = colors.text))
        }
    }
}

/**
 * "Audio for this channel" (mockup `23-channel-audio`, desktop `ChannelAudioDialog`): presets,
 * Music quality, low-latency mode and the bitrate cap, each of which can follow the global
 * setting. Saved on this phone only; applies whenever the user is in the channel.
 */
@Composable
private fun ChannelAudioSheet(ui: ChannelAudioUi, actions: VoiceQualityController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    val colors = MumcordTheme.colors
    val onOff = { on: Boolean -> if (on) R.string.channel_audio_on else R.string.channel_audio_off }
    SheetOverlay(stringResource(R.string.channel_audio_title), actions::close, topInsets, bottomInsets) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.testTag(CHANNEL_AUDIO_SHEET_TEST_TAG),
        ) {
            MumcordIcon(MumcordIcons.Hash, contentDescription = null, tint = colors.textMuted, size = MumcordSize.iconSm)
            BasicText(
                listOf(ui.channelName, ui.serverName).filter { it.isNotEmpty() }.joinToString(" · "),
                style = MumcordTheme.typography.body.copy(color = colors.textSecondary),
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2), modifier = Modifier.selectableGroup()) {
            ChannelAudioPreset.entries.forEach { preset ->
                PresetCard(preset, selected = ui.preset == preset, onClick = { actions.choosePreset(preset) }, modifier = Modifier.weight(1f))
            }
        }
        MumcordList(horizontalMargin = 0.dp, background = colors.bgHover) {
            QualitySwitchRow(
                title = stringResource(R.string.quality_music),
                description = stringResource(if (ui.lowLatency) R.string.quality_music_included else R.string.channel_audio_music_sub),
                checked = ui.musicQuality || ui.lowLatency,
                onCheckedChange = { on -> actions.editChannelAudio { it.copy(musicQuality = on) } },
                enabled = !ui.lowLatency,
                divider = false,
                testTag = CHANNEL_AUDIO_MUSIC_TEST_TAG,
            ) {
                if (!ui.lowLatency) {
                    FollowLine(ui.profile.musicQuality == null, stringResource(onOff(ui.global?.musicQuality ?: false))) {
                        actions.editChannelAudio { it.copy(musicQuality = null) }
                    }
                }
            }
            QualitySwitchRow(
                title = stringResource(R.string.quality_low_latency),
                description = stringResource(R.string.channel_audio_low_latency_sub),
                checked = ui.lowLatency,
                onCheckedChange = { on -> actions.editChannelAudio { it.copy(lowLatency = on) } },
                beta = true,
                testTag = CHANNEL_AUDIO_LOW_LATENCY_TEST_TAG,
            ) {
                FollowLine(ui.profile.lowLatency == null, stringResource(onOff(ui.global?.lowLatency ?: false))) {
                    actions.editChannelAudio { it.copy(lowLatency = null) }
                }
            }
            ChannelBitrate(ui, actions)
        }
        BasicText(stringResource(R.string.channel_audio_note), style = MumcordTheme.typography.small.copy(color = colors.textSecondary))
        Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3), verticalAlignment = Alignment.CenterVertically) {
            if (ui.hasProfile) {
                MumcordButton(
                    text = stringResource(R.string.channel_audio_remove),
                    onClick = { actions.saveChannelAudio(remove = true) },
                    style = MumcordButtonStyle.Ghost,
                    enabled = !ui.busy,
                    modifier = Modifier.testTag(CHANNEL_AUDIO_REMOVE_TEST_TAG),
                )
            }
            MumcordButton(
                text = stringResource(R.string.channel_audio_save),
                onClick = { actions.saveChannelAudio() },
                enabled = ui.loaded && !ui.busy,
                modifier = Modifier.weight(1f).testTag(CHANNEL_AUDIO_SAVE_TEST_TAG),
            )
        }
    }
}

@Composable
private fun PresetCard(preset: ChannelAudioPreset, selected: Boolean, onClick: () -> Unit, modifier: Modifier) {
    val colors = MumcordTheme.colors
    val shape = RoundedCornerShape(16.dp)
    val (name, hint) = when (preset) {
        ChannelAudioPreset.Voice -> stringResource(R.string.channel_audio_preset_voice) to stringResource(R.string.channel_audio_preset_voice_sub)
        ChannelAudioPreset.Music -> stringResource(R.string.channel_audio_preset_music) to
            stringResource(R.string.channel_audio_preset_music_sub, MUSIC_PRESET_KBPS.toInt())
        ChannelAudioPreset.Jam -> stringResource(R.string.channel_audio_preset_jam) to stringResource(R.string.channel_audio_preset_jam_sub)
    }
    Column(
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = modifier
            .clip(shape)
            .background(colors.bgHover)
            .border(if (selected) 2.dp else 1.dp, if (selected) colors.accent else colors.border, shape)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .semantics(mergeDescendants = true) {}
            .padding(MumcordSpace.s3)
            .testTag(CHANNEL_AUDIO_PRESET_TEST_TAG_PREFIX + preset.name),
    ) {
        BasicText(name, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
        BasicText(hint, style = MumcordTheme.typography.small.copy(color = colors.textSecondary))
    }
}

/** "Follows global setting (off)" while a value follows it, otherwise the way back to it. */
@Composable
private fun FollowLine(follows: Boolean, global: String, onFollow: () -> Unit) {
    val colors = MumcordTheme.colors
    if (follows) {
        Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = MumcordSpace.s1)) {
            MumcordIcon(MumcordIcons.Check, contentDescription = null, tint = colors.textSecondary, size = MumcordSize.iconSm)
            BasicText(stringResource(R.string.channel_audio_follows, global), style = MumcordTheme.typography.small.copy(color = colors.textSecondary))
        }
    } else {
        BasicText(
            stringResource(R.string.channel_audio_follow, global),
            style = MumcordTheme.typography.smallStrong.copy(color = colors.accentText),
            modifier = Modifier
                .defaultMinSize(minHeight = MumcordSize.touchVisual)
                .clickable(role = Role.Button, onClick = onFollow)
                .padding(top = MumcordSpace.s2),
        )
    }
}

@Composable
private fun ChannelBitrate(ui: ChannelAudioUi, actions: VoiceQualityController) {
    val colors = MumcordTheme.colors
    val slider = BitrateSlider(ui.bitrateKbps, BITRATE_OPUS_MAX_KBPS, maxKnown = true)
    val title = stringResource(R.string.channel_audio_bitrate)
    val value = bitrateText(slider)
    Column(Modifier.fillMaxWidth().drawTopLine(colors.border).padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s3)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            BasicText(title, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text), modifier = Modifier.weight(1f))
            BasicText(value, style = MumcordTheme.typography.bodyStrong.copy(color = colors.text))
        }
        MumcordSlider(
            value = slider.fraction,
            onValueChange = { fraction ->
                val kbps = slider.capAt(fraction) ?: BITRATE_OPUS_MAX_KBPS
                actions.editChannelAudio { it.copy(bitrateKbps = kbps) }
            },
            contentDescription = title,
            stateDescription = value,
            modifier = Modifier.padding(horizontal = MumcordSpace.s1).testTag(CHANNEL_AUDIO_BITRATE_TEST_TAG),
        )
        Row {
            BasicText(kbpsText(BITRATE_MIN_KBPS), style = MumcordTheme.typography.caption.copy(color = colors.textMuted), modifier = Modifier.weight(1f))
            BasicText(
                ui.serverLimitKbps?.let { stringResource(R.string.channel_audio_server_limit, it.toInt()) }
                    ?: stringResource(R.string.channel_audio_no_server_limit),
                style = MumcordTheme.typography.caption.copy(color = colors.textMuted),
            )
        }
        val global = ui.global?.let { if (it.bitrateKbps == null) stringResource(R.string.quality_max) else kbpsText(it.bitrateKbps ?: BITRATE_OPUS_MAX_KBPS) }
            ?: stringResource(R.string.quality_none)
        FollowLine(ui.profile.bitrateKbps == null, global) { actions.editChannelAudio { it.copy(bitrateKbps = null) } }
    }
}

private const val DISABLED_ALPHA = 0.5f
