// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.ChannelAudioProfile
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.VoiceQualityChange
import app.mumcord.mobile.bridge.VoiceQualitySettings
import app.mumcord.mobile.bridge.VoiceSettings
import app.mumcord.mobile.session.Outcome
import app.mumcord.mobile.session.SessionRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** How often the live figures are read while a screen shows them. */
private const val LINK_INTERVAL_MS = 1_000L

/** At most one bitrate change per this time while the slider is dragged, as on the desktop. */
private const val BITRATE_THROTTLE_MS = 100L

/**
 * Voice quality (mobile issues #48, #49): the noise suppression level, the bitrate, Music
 * quality and low-latency mode of Settings → Voice and of the voice quality panel, and the audio
 * profile of a channel. Every change is saved at once; a failure is shown like a refusal.
 *
 * The values and the live figures are read only while a screen shows them: the settings and the
 * voice view with its ping chip run [watch] while they are on screen.
 */
class VoiceQualityController(
    private val repository: SessionRepository,
    private val scope: CoroutineScope,
) {
    private val mutableLocal = MutableStateFlow(VoiceQualityLocal())
    val local: StateFlow<VoiceQualityLocal> = mutableLocal.asStateFlow()

    /** Opens a screen elsewhere: "Voice settings" in the panel. */
    var onOpenVoiceSettings: () -> Unit = {}

    /**
     * Runs while a screen shows the values (a `LaunchedEffect`): reads them, again whenever the
     * engine says they changed, and the live figures every second while connected.
     */
    suspend fun watch(): Unit = coroutineScope {
        launch {
            repository.state.map { it.voiceSettingsChanges }.distinctUntilChanged().collect { reload() }
        }
        repository.state.map { it.showsServer }.distinctUntilChanged().collectLatest { server ->
            while (server) {
                val link = repository.voiceLink()
                mutableLocal.update { it.copy(link = link) }
                delay(LINK_INTERVAL_MS)
            }
        }
    }

    init {
        scope.launch {
            repository.state.map { it.showsServer }.distinctUntilChanged().collect { server ->
                if (!server) mutableLocal.update { it.copy(link = null, sheet = null) }
            }
        }
        // The slider sends its newest value, at most every BITRATE_THROTTLE_MS: the state flow
        // keeps only the latest one while a change is being saved.
        scope.launch {
            mutableLocal.map { it.bitrateDrag }.distinctUntilChanged().filterNotNull().collect { drag ->
                val change = VoiceQualityChange.Bitrate(drag.kbps)
                val outcome = if (drag.panel) repository.adjustVoiceQuality(change) else repository.setVoiceQuality(change)
                if (outcome is Outcome.Failed) repository.reportFailure()
                reload()
                // The drag ends once the engine has its last value.
                mutableLocal.update { if (it.bitrateDrag == drag) it.copy(bitrateDrag = null) else it }
                delay(BITRATE_THROTTLE_MS)
            }
        }
    }

    fun setNoiseSuppression(level: NoiseSuppression) = save({ it.copy(noiseSuppression = level) }) {
        repository.setNoiseSuppression(level)
    }

    /** Settings → Voice: a new cap, null for "Max"; applied while the slider moves. */
    fun dragBitrate(kbps: UInt?) = mutableLocal.update { it.copy(bitrateDrag = BitrateDrag(kbps, panel = false)) }

    /** The panel's slider: the channel profile in effect has it, if it sets the bitrate. */
    fun dragPanelBitrate(kbps: UInt?) = mutableLocal.update { it.copy(bitrateDrag = BitrateDrag(kbps, panel = true)) }

    fun setMusicQuality(on: Boolean, panel: Boolean = false) =
        change(VoiceQualityChange.MusicQuality(on), panel) { it.copy(musicQuality = on) }

    fun setLowLatency(on: Boolean, panel: Boolean = false) =
        change(VoiceQualityChange.LowLatency(on), panel) { it.copy(lowLatency = on) }

    fun openPanel() = mutableLocal.update { it.copy(sheet = VoiceQualitySheet.Panel) }

    /** "Voice settings" in the panel. */
    fun openVoiceSettings() {
        close()
        onOpenVoiceSettings()
    }

    /** "Audio for this channel" from the channel menu. */
    fun openChannelAudio(channelId: UInt) {
        mutableLocal.update { it.copy(sheet = VoiceQualitySheet.ChannelAudio(channelId)) }
        scope.launch {
            // The sheet shows the global values and the server limit; the channel menu does not
            // read them.
            if (mutableLocal.value.voice == null) reload()
            if (mutableLocal.value.link == null && repository.state.value.showsServer) {
                val link = repository.voiceLink()
                mutableLocal.update { it.copy(link = link) }
            }
            when (val saved = repository.channelAudioProfile(channelId)) {
                is Outcome.Ok -> updateChannelAudio(channelId) { it.copy(loaded = true, saved = saved.value) }
                is Outcome.Failed -> {
                    close()
                    repository.reportFailure()
                }
            }
        }
    }

    fun choosePreset(preset: ChannelAudioPreset) = editChannelAudio { preset.profile }

    fun editChannelAudio(change: (ChannelAudioProfile) -> ChannelAudioProfile) {
        val sheet = mutableLocal.value.sheet as? VoiceQualitySheet.ChannelAudio ?: return
        val profile = sheet.draft ?: sheet.saved ?: ChannelAudioPreset.Voice.profile
        updateChannelAudio(sheet.channelId) { it.copy(draft = change(profile)) }
    }

    /** "Save": the shown profile; "Remove profile": none. Both close the sheet. */
    fun saveChannelAudio(remove: Boolean = false) {
        val sheet = mutableLocal.value.sheet as? VoiceQualitySheet.ChannelAudio ?: return
        val profile = if (remove) null else sheet.draft ?: sheet.saved ?: ChannelAudioPreset.Voice.profile
        updateChannelAudio(sheet.channelId) { it.copy(busy = true) }
        scope.launch {
            when (repository.setChannelAudioProfile(sheet.channelId, profile)) {
                is Outcome.Ok -> {
                    close()
                    reload()
                }
                is Outcome.Failed -> {
                    updateChannelAudio(sheet.channelId) { it.copy(busy = false) }
                    repository.reportFailure()
                }
            }
        }
    }

    fun close() = mutableLocal.update { it.copy(sheet = null) }

    private fun updateChannelAudio(channelId: UInt, change: (VoiceQualitySheet.ChannelAudio) -> VoiceQualitySheet.ChannelAudio) =
        mutableLocal.update { local ->
            val sheet = local.sheet as? VoiceQualitySheet.ChannelAudio
            if (sheet?.channelId == channelId) local.copy(sheet = change(sheet)) else local
        }

    /**
     * A switch: shown at once, saved, and read back. From the panel a value the channel profile
     * sets changes in the profile, which only the engine's answer shows.
     */
    private fun change(change: VoiceQualityChange, panel: Boolean, shown: (VoiceQualitySettings) -> VoiceQualitySettings) =
        save({ voice -> if (panel) voice else voice.copy(quality = shown(voice.quality)) }) {
            if (panel) repository.adjustVoiceQuality(change) else repository.setVoiceQuality(change)
        }

    private fun save(shown: (VoiceSettings) -> VoiceSettings, call: suspend () -> Outcome<Unit>) {
        mutableLocal.update { local -> local.copy(voice = local.voice?.let(shown)) }
        scope.launch {
            if (call() is Outcome.Failed) repository.reportFailure()
            reload()
        }
    }

    private suspend fun reload() {
        val voice = repository.voiceSettings() ?: return repository.reportFailure()
        mutableLocal.update { it.copy(voice = voice) }
    }
}
