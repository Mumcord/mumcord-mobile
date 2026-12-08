// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.ChannelAudioProfile
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.VoiceQualitySettings
import app.mumcord.mobile.platform.call.AudioOutput
import app.mumcord.mobile.platform.call.OutputKind
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.MOCKUP_GAMING
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.mockupVoiceServer
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Noise suppression level, bitrate, Music quality, low-latency mode and channel profiles (mobile issues #48, #49). */
@OptIn(ExperimentalCoroutinesApi::class)
class VoiceQualityTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val mobileData = MutableStateFlow(false)

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    private suspend fun TestScope.connected(): AppViewModel {
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, mockupVoiceServer(), servers = listOf(savedServer(1, "Nordlicht"))).also { engine = it }
            },
            scope = backgroundScope,
            engineDispatcher = dispatcher,
            log = {},
        )
        repository.loadServers()
        val viewModel = AppViewModel(
            repository,
            DoneSetup,
            FakeLocalNetworkGateway(),
            FakeMicrophoneAccess(),
            onMobileData = mobileData,
        )
        backgroundScope.launch { viewModel.uiState.collect() }
        backgroundScope.launch { viewModel.moreState.collect() }
        backgroundScope.launch { viewModel.voiceQualityState.collect() }
        runCurrent()
        viewModel.connect(1)
        runCurrent()
        return viewModel
    }

    private val AppViewModel.quality get() = voiceQualityState.value

    /** What the app does while the settings or the voice view are on screen. */
    private fun TestScope.watch(viewModel: AppViewModel) {
        backgroundScope.launch { viewModel.voiceQuality.watch() }
    }

    @Test
    fun theSliderRunsFrom16ToTheServersMaximumWithMaxAtTheFarRight() {
        val slider = bitrateSlider(96u, 128u)
        assertEquals(80f / 112f, slider.fraction, 0.001f)
        assertFalse(slider.atMax)
        assertEquals(16u, slider.capAt(0f))
        assertEquals(72u, slider.capAt(0.5f))
        assertNull("The far right is Max", slider.capAt(1f))
        assertTrue("Max shows as Max", bitrateSlider(null, 128u).atMax)
        assertTrue("A cap above the maximum shows as Max", bitrateSlider(256u, 128u).atMax)
        val unknown = bitrateSlider(96u, null)
        assertFalse(unknown.maxKnown)
        assertEquals("Opus' limit while the server says nothing", 510u, unknown.maxKbps)
    }

    @Test
    fun theSettingsShowTheEnginesValuesAndTheBitrateSentNow() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        runCurrent()
        assertNull("Nothing is read while nothing shows it", viewModel.quality.settings)
        watch(viewModel)
        runCurrent()

        val settings = checkNotNull(viewModel.quality.settings)
        assertEquals(NoiseSuppression.STANDARD, settings.noiseSuppression)
        assertEquals(bitrateSlider(96u, 128u), settings.bitrate)
        assertEquals(72u, settings.sendingNowKbps)
        assertFalse(settings.musicQuality || settings.lowLatency)

        // The live figures are read again every second while the settings are open.
        engine.link = engine.link?.copy(sendBitrateKbps = 40u)
        advanceTimeBy(1_100)
        assertEquals(40u, viewModel.quality.settings?.sendingNowKbps)
    }

    @Test
    fun theLevelTheSwitchesAndTheBitrateAreSaved() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        watch(viewModel)
        runCurrent()

        viewModel.more.selectNoiseSuppression(NoiseSuppression.OFF)
        viewModel.voiceQuality.setLowLatency(true)
        viewModel.voiceQuality.dragBitrate(40u)
        runCurrent()
        assertEquals(NoiseSuppression.OFF, engine.noiseSuppression)
        assertEquals(VoiceQualitySettings(musicQuality = false, lowLatency = true, bitrateKbps = 40u), engine.voiceQuality)

        // Dragging on: only the newest value is sent once the last one is saved.
        viewModel.voiceQuality.dragBitrate(50u)
        viewModel.voiceQuality.dragBitrate(60u)
        viewModel.voiceQuality.dragBitrate(null)
        advanceTimeBy(500)
        runCurrent()
        assertNull("Max", engine.voiceQuality.bitrateKbps)
        val shown = checkNotNull(viewModel.quality.settings)
        assertTrue(shown.bitrate.atMax)
        assertTrue("Low-latency mode includes Music quality", shown.musicQuality)
        assertEquals(NoiseSuppression.OFF, shown.noiseSuppression)
    }

    @Test
    fun lowLatencyWarnsOnTheSpeakerAndOnMobileData() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.more.openSettings()
        watch(viewModel)
        runCurrent()
        viewModel.voiceQuality.setLowLatency(true)
        runCurrent()
        val local = viewModel.voiceQuality.local.value
        val speaker = OutputState(current = AudioOutput("speaker", OutputKind.Speaker, "Speaker"))
        val headset = OutputState(current = AudioOutput("buds", OutputKind.Bluetooth, "Buds"))
        val session = viewModel.uiState.value.session

        val onSpeaker = voiceQualityUiState(local, session, speaker, onMobileData = true, serverName = "Nordlicht").settings!!
        assertTrue(onSpeaker.warnSpeaker)
        assertTrue(onSpeaker.warnMobileData)
        val onHeadset = voiceQualityUiState(local, session, headset, onMobileData = false, serverName = "Nordlicht").settings!!
        assertFalse(onHeadset.warnSpeaker || onHeadset.warnMobileData)
    }

    @Test
    fun theChannelProfileIsSavedAndThePanelChangesWhatItSets() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.voiceQuality.openChannelAudio(MOCKUP_LOBBY)
        runCurrent()
        var sheet = checkNotNull(viewModel.quality.channelAudio)
        assertTrue(sheet.loaded)
        assertFalse("No profile yet", sheet.hasProfile)
        assertEquals(ChannelAudioPreset.Voice, sheet.preset)
        assertEquals("Lobby", sheet.channelName)

        viewModel.voiceQuality.choosePreset(ChannelAudioPreset.Music)
        viewModel.voiceQuality.editChannelAudio { it.copy(bitrateKbps = 64u) }
        runCurrent()
        sheet = checkNotNull(viewModel.quality.channelAudio)
        assertNull("Changed after the preset: no preset is marked", sheet.preset)
        viewModel.voiceQuality.saveChannelAudio()
        runCurrent()
        assertNull("Saving closes the sheet", viewModel.quality.channelAudio)
        val saved = ChannelAudioProfile(musicQuality = true, lowLatency = null, bitrateKbps = 64u)
        assertEquals(saved, engine.channelAudioProfiles[MOCKUP_LOBBY])

        // The user is in the Lobby: the panel shows the profile's values and changes them there.
        viewModel.voiceQuality.openPanel()
        runCurrent()
        val panel = checkNotNull(viewModel.quality.panel)
        assertTrue(panel.quality.profileBitrate && panel.quality.profileMusic)
        assertFalse(panel.quality.profileLowLatency)
        assertEquals(64u, panel.quality.bitrate.kbps)
        assertEquals(24u, panel.pingMs)
        viewModel.voiceQuality.dragPanelBitrate(32u)
        viewModel.voiceQuality.setLowLatency(true, panel = true)
        runCurrent()
        assertEquals(32u, engine.channelAudioProfiles[MOCKUP_LOBBY]?.bitrateKbps)
        assertEquals("The global cap stays", 96u, engine.voiceQuality.bitrateKbps)
        assertTrue("The profile follows the global low latency, so that changes", engine.voiceQuality.lowLatency)

        // Another channel has no profile; removing the Lobby's brings the global values back.
        viewModel.voiceQuality.close()
        viewModel.voiceQuality.openChannelAudio(MOCKUP_GAMING)
        runCurrent()
        assertFalse(checkNotNull(viewModel.quality.channelAudio).hasProfile)
        viewModel.voiceQuality.openChannelAudio(MOCKUP_LOBBY)
        runCurrent()
        assertTrue(checkNotNull(viewModel.quality.channelAudio).hasProfile)
        viewModel.voiceQuality.saveChannelAudio(remove = true)
        runCurrent()
        assertNull(engine.channelAudioProfiles[MOCKUP_LOBBY])
    }

    @Test
    fun voiceSettingsInThePanelOpensTheSettings() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.connected.openVoice()
        watch(viewModel)
        viewModel.voiceQuality.openPanel()
        runCurrent()
        assertNotNull(viewModel.quality.panel)
        assertEquals("The chip shows the ping", 24u, viewModel.quality.pingMs)

        viewModel.voiceQuality.openVoiceSettings()
        runCurrent()
        assertNull(viewModel.quality.panel)
        assertEquals(ConnectedTab.More, viewModel.connected.local.value.tab)
        assertFalse(viewModel.connected.local.value.voiceOpen)
        assertEquals(MorePage.Settings, viewModel.more.local.value.page)
    }
}
