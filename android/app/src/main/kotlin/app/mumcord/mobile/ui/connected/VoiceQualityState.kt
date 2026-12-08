// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.ChannelAudioProfile
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.VoiceLink
import app.mumcord.mobile.bridge.VoiceQualitySettings
import app.mumcord.mobile.bridge.VoiceSettings
import app.mumcord.mobile.platform.call.OutputKind
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.SessionState

/** Lowest bitrate cap the sliders offer, in kbit/s (desktop FR-2.64). */
const val BITRATE_MIN_KBPS: UInt = 16u

/** Opus' own limit: the range while no server tells a lower maximum, and "Max" of a channel profile. */
const val BITRATE_OPUS_MAX_KBPS: UInt = 510u

/** From this share of the server limit the bandwidth meter warns, as on the desktop. */
const val BANDWIDTH_WARNING_PERMILLE: UInt = 800u

/**
 * The quick presets of "Audio for this channel", as on the desktop, except that "Music" caps
 * the bitrate at "Max" as mockup `23-channel-audio` shows, not at the desktop's 256 kbit/s.
 */
enum class ChannelAudioPreset(val profile: ChannelAudioProfile) {
    /** Everything follows the global settings. */
    Voice(ChannelAudioProfile(musicQuality = null, lowLatency = null, bitrateKbps = null)),
    Music(ChannelAudioProfile(musicQuality = true, lowLatency = null, bitrateKbps = BITRATE_OPUS_MAX_KBPS)),
    Jam(ChannelAudioProfile(musicQuality = null, lowLatency = true, bitrateKbps = null)),
    ;

    companion object {
        /** The preset [profile] equals, if any; the sheet marks it as chosen. */
        fun of(profile: ChannelAudioProfile): ChannelAudioPreset? = entries.firstOrNull { it.profile == profile }
    }
}

/** The voice quality sheets: the panel of the voice view and "Audio for this channel". */
sealed interface VoiceQualitySheet {
    data object Panel : VoiceQualitySheet

    /**
     * The profile of one channel. [saved] is what the phone keeps for it, null when it has
     * none; [draft] the edited profile, null until the user changed something.
     */
    data class ChannelAudio(
        val channelId: UInt,
        val loaded: Boolean = false,
        val saved: ChannelAudioProfile? = null,
        val draft: ChannelAudioProfile? = null,
        val busy: Boolean = false,
    ) : VoiceQualitySheet
}

data class VoiceQualityLocal(
    /** Read whenever a screen that shows it opens and when the engine says it changed. */
    val voice: VoiceSettings? = null,
    /** The live figures, read every second while a screen shows them. */
    val link: VoiceLink? = null,
    /** The bitrate being dragged, until the engine has it; null for "Max". */
    val bitrateDrag: BitrateDrag? = null,
    val sheet: VoiceQualitySheet? = null,
)

/** A dragged bitrate and whether it came from the panel (which may change the channel profile). */
data class BitrateDrag(val kbps: UInt?, val panel: Boolean)

/** A bitrate slider from 16 kbit/s to [maxKbps]; [kbps] is at most [maxKbps]. */
data class BitrateSlider(val kbps: UInt, val maxKbps: UInt, val maxKnown: Boolean) {
    /** The far right is "Max": the full maximum. */
    val atMax: Boolean get() = kbps >= maxKbps

    /** Position on the track, 0 to 1. */
    val fraction: Float
        get() = if (maxKbps <= BITRATE_MIN_KBPS) {
            1f
        } else {
            (kbps - BITRATE_MIN_KBPS).toFloat() / (maxKbps - BITRATE_MIN_KBPS).toFloat()
        }

    /** The cap for a position on the track; null at the far right ("Max"). */
    fun capAt(fraction: Float): UInt? {
        val span = (maxKbps - BITRATE_MIN_KBPS).toFloat()
        val kbps = BITRATE_MIN_KBPS + Math.round(fraction.coerceIn(0f, 1f) * span).toUInt()
        return kbps.takeIf { it < maxKbps }
    }
}

/** The bitrate slider for a stored cap (null is "Max") and the server's maximum. */
fun bitrateSlider(cap: UInt?, serverMaxKbps: UInt?): BitrateSlider {
    val max = maxOf(serverMaxKbps ?: BITRATE_OPUS_MAX_KBPS, BITRATE_MIN_KBPS)
    return BitrateSlider(kbps = minOf(cap ?: max, max), maxKbps = max, maxKnown = serverMaxKbps != null)
}

/** Settings → Voice and the panel: the values and what they show. */
data class VoiceQualityUi(
    val noiseSuppression: NoiseSuppression,
    val bitrate: BitrateSlider,
    val musicQuality: Boolean,
    val lowLatency: Boolean,
    /** Which of the values the channel profile in effect sets; only the panel marks them. */
    val profileBitrate: Boolean = false,
    val profileMusic: Boolean = false,
    val profileLowLatency: Boolean = false,
    /** Null without voice on a server. */
    val sendingNowKbps: UInt?,
    /** Low-latency mode is on while the voice plays on the phone's speaker. */
    val warnSpeaker: Boolean,
    /** Low-latency mode is on while the phone is on mobile data. */
    val warnMobileData: Boolean,
)

/** The voice quality panel of the voice view (mockup `24-voice-quality-panel`). */
data class VoiceQualityPanelUi(
    val quality: VoiceQualityUi,
    val pingMs: UInt?,
    val lossPermille: UShort?,
    val serverName: String,
    val bandwidthKbps: UInt?,
    val serverLimitKbps: UInt?,
    val bandwidthPermille: UInt?,
)

/** "Audio for this channel" (mockup `23-channel-audio`). */
data class ChannelAudioUi(
    val channelName: String,
    val serverName: String,
    val loaded: Boolean,
    val profile: ChannelAudioProfile,
    val preset: ChannelAudioPreset?,
    val global: VoiceQualitySettings?,
    val serverLimitKbps: UInt?,
    /** "Remove profile" is offered for a channel that has one. */
    val hasProfile: Boolean,
    val busy: Boolean,
) {
    val lowLatency: Boolean get() = profile.lowLatency ?: global?.lowLatency ?: false
    val musicQuality: Boolean get() = profile.musicQuality ?: global?.musicQuality ?: false

    /** The cap the slider shows: the profile's, or the global one it follows ("Max" is 510). */
    val bitrateKbps: UInt get() = profile.bitrateKbps ?: global?.let { it.bitrateKbps ?: BITRATE_OPUS_MAX_KBPS } ?: BITRATE_OPUS_MAX_KBPS
}

data class VoiceQualityUiState(
    /** Null until the voice settings were read. */
    val settings: VoiceQualityUi? = null,
    /** The ping on the voice view's chip; null until measured. */
    val pingMs: UInt? = null,
    val panel: VoiceQualityPanelUi? = null,
    val channelAudio: ChannelAudioUi? = null,
)

/** The voice quality screens as values. */
fun voiceQualityUiState(
    local: VoiceQualityLocal,
    session: SessionState,
    output: OutputState,
    onMobileData: Boolean,
    serverName: String,
): VoiceQualityUiState {
    val voice = local.voice ?: return VoiceQualityUiState(pingMs = local.link?.pingMs)
    val link = local.link.takeIf { session.showsServer }
    val warn = { lowLatency: Boolean -> lowLatency && output.current?.kind == OutputKind.Speaker }
    fun ui(values: VoiceQualitySettings, panel: Boolean): VoiceQualityUi {
        val drag = local.bitrateDrag?.takeIf { it.panel == panel }
        val cap = if (drag != null) drag.kbps else values.bitrateKbps
        val profile = voice.activeProfile?.profile.takeIf { panel }
        return VoiceQualityUi(
            noiseSuppression = voice.noiseSuppression,
            bitrate = bitrateSlider(cap, voice.bitrateMaxKbps),
            musicQuality = values.musicQuality || values.lowLatency,
            lowLatency = values.lowLatency,
            profileBitrate = profile?.bitrateKbps != null,
            profileMusic = profile?.musicQuality != null,
            profileLowLatency = profile?.lowLatency != null,
            sendingNowKbps = link?.sendBitrateKbps?.takeIf { voice.bitrateMaxKbps != null },
            warnSpeaker = warn(values.lowLatency),
            warnMobileData = values.lowLatency && onMobileData,
        )
    }
    val panel = (local.sheet as? VoiceQualitySheet.Panel)?.let {
        VoiceQualityPanelUi(
            quality = ui(voice.effectiveQuality, panel = true),
            pingMs = link?.pingMs,
            lossPermille = link?.lossPermille,
            serverName = serverName,
            bandwidthKbps = link?.bandwidthKbps,
            serverLimitKbps = link?.serverLimitKbps,
            bandwidthPermille = link?.bandwidthPermille,
        )
    }
    val channelAudio = (local.sheet as? VoiceQualitySheet.ChannelAudio)?.let { sheet ->
        val profile = sheet.draft ?: sheet.saved ?: ChannelAudioPreset.Voice.profile
        ChannelAudioUi(
            channelName = session.server?.channels?.get(sheet.channelId)?.name.orEmpty(),
            serverName = serverName,
            loaded = sheet.loaded,
            profile = profile,
            preset = ChannelAudioPreset.of(profile),
            global = voice.quality,
            serverLimitKbps = link?.serverLimitKbps,
            hasProfile = sheet.saved != null,
            busy = sheet.busy,
        )
    }
    return VoiceQualityUiState(
        settings = ui(voice.quality, panel = false),
        pingMs = link?.pingMs,
        panel = panel,
        channelAudio = channelAudio,
    )
}
