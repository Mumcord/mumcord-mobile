// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.debug

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.filterToOne
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onChildren
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.EchoCancellation
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.TalkMode
import app.mumcord.mobile.bridge.VoiceLink
import app.mumcord.mobile.bridge.VoiceQualitySettings
import app.mumcord.mobile.bridge.VoiceSettings
import app.mumcord.mobile.bridge.WhisperTarget
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.platform.call.AudioOutput
import app.mumcord.mobile.platform.call.OutputKind
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.MOCKUP_JONAS
import app.mumcord.mobile.session.MOCKUP_LEA
import app.mumcord.mobile.session.MOCKUP_MUSIC
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.fold
import app.mumcord.mobile.session.mockupVoiceServer
import app.mumcord.mobile.ui.connected.ConnectedController
import app.mumcord.mobile.ui.connected.ConnectedLocal
import app.mumcord.mobile.ui.connected.ConnectedSheetHost
import app.mumcord.mobile.ui.connected.ConnectedShell
import app.mumcord.mobile.ui.connected.VOICE_HOLD_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_LEVEL_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_MUTE_TEST_TAG
import app.mumcord.mobile.ui.connected.ChannelAudioPreset
import app.mumcord.mobile.ui.connected.VoiceQualityController
import app.mumcord.mobile.ui.connected.VoiceQualityLocal
import app.mumcord.mobile.ui.connected.VoiceQualitySheet
import app.mumcord.mobile.ui.connected.VoiceQualitySheetHost
import app.mumcord.mobile.ui.connected.VoiceQualityUiState
import app.mumcord.mobile.ui.connected.connectedUiState
import app.mumcord.mobile.ui.connected.voiceQualityUiState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Draws the voice bar, the full voice view and the whisper bar in both themes at the size of
 * the mockups, with the people of mockup `03-voice-expanded`: everybody in the Lobby.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE_QUALIFIERS)
class VoiceScreenshotTest {
    @get:Rule
    val composeRule = createComposeRule()

    // The status bar and home indicator areas of the mockup's phone.
    private val top = WindowInsets(top = 47.dp)
    private val bottom = WindowInsets(bottom = 34.dp)

    private val scope = CoroutineScope(Dispatchers.Unconfined)
    private lateinit var engine: FakeEngine

    // The fake engine only supplies the microphone level; nothing is tapped in a screenshot.
    private val repository = SessionRepository(
        { listener -> FakeEngine(listener, mockupVoiceServer()).also { engine = it } },
        scope,
        Dispatchers.Unconfined,
        log = {},
    )
    private val actions = ConnectedController(repository, scope)
    private val chatActions = screenshotChatController(repository, scope)
    private val messages = ScreenshotMessages(repository, actions, scope)
    private val more = ScreenshotMore(repository, actions, scope)
    private val voiceQuality = VoiceQualityController(repository, scope)

    /** The voice settings of mockups `24-voice-quality-panel` and `23-channel-audio`. */
    private val mockupVoice = VoiceSettings(
        talkMode = TalkMode.PUSH_TO_TALK,
        noiseSuppression = NoiseSuppression.STANDARD,
        autoGain = true,
        echoCancellation = EchoCancellation.SYSTEM,
        bitrateLimitKbps = null,
        quality = VoiceQualitySettings(musicQuality = false, lowLatency = false, bitrateKbps = 96u),
        effectiveQuality = VoiceQualitySettings(musicQuality = false, lowLatency = false, bitrateKbps = 96u),
        activeProfile = null,
        bitrateMaxKbps = 128u,
    )
    private val mockupLink = VoiceLink(
        pingMs = 24u,
        lossPermille = 0u,
        sendBitrateKbps = 72u,
        serverLimitKbps = 128u,
        bandwidthKbps = 84u,
        bandwidthPermille = 656u,
    )

    private fun quality(sheet: VoiceQualitySheet?, session: SessionState): VoiceQualityUiState = voiceQualityUiState(
        VoiceQualityLocal(voice = mockupVoice, link = mockupLink, sheet = sheet),
        session,
        OutputState(),
        onMobileData = false,
        serverName = "Nordlicht",
    )

    private fun session(talkMode: TalkMode, selfMuted: Boolean = false, selfTalking: Boolean = false): SessionState {
        val server = mockupVoiceServer()
        return listOf(
            BridgeEvent.ConnectionChanged(ConnectionState.Connected),
            BridgeEvent.ServerSynced(
                server.copy(
                    people = server.people.map {
                        if (it.session == MOCKUP_LEA) it.copy(selfMuted = selfMuted, talking = selfTalking) else it
                    },
                ),
            ),
        ).fold(SessionState(talkMode = talkMode)) { state, event -> state.fold(event) }
    }

    @After
    fun tearDown() = scope.cancel()

    private fun capture(
        name: String,
        dark: Boolean,
        local: ConnectedLocal,
        session: SessionState = session(TalkMode.PUSH_TO_TALK),
        output: OutputState = OutputState(),
        askOutput: Boolean = false,
        quality: VoiceQualityUiState? = null,
    ) = composeRule.captureScreenshot("$name-${if (dark) "dark" else "light"}") {
        val state = checkNotNull(
            connectedUiState(session, local, "Nordlicht", output = output, askOutput = askOutput),
        )
        MumcordTheme(darkTheme = dark) {
            Box(Modifier.fillMaxSize()) {
                ConnectedShell(
                    state,
                    actions,
                    onDisconnect = {},
                    onMicrophone = {},
                    chat = null,
                    chatBadge = 0,
                    chatActions = chatActions,
                    chatEnvironment = screenshotChatEnvironment(),
                    messages = messages.state(session),
                    messagesActions = messages.actions,
                    conversation = null,
                    conversationActions = messages.conversationActions,
                    more = more.state(session),
                    moreActions = more.actions,
                    onNotificationSettings = {},
                    onIdentities = {},
                    topInsets = top,
                    bottomInsets = bottom,
                    voicePingMs = quality?.pingMs,
                    onVoiceQuality = quality?.let { {} },
                )
                quality?.let { VoiceQualitySheetHost(it, voiceQuality, top, bottom) }
                state.sheet?.let {
                    ConnectedSheetHost(
                        it,
                        actions,
                        top,
                        bottom,
                        onMicrophoneContinue = {},
                        onMicrophoneNotNow = {},
                        messages = messages.state(session),
                        messagesActions = messages.actions,
                    )
                }
            }
        }
    }

    // Mockup `24-voice-quality-panel` (mobile issue #48): the chip and the panel over the voice view.
    private fun qualityPanel(dark: Boolean) {
        val session = session(TalkMode.PUSH_TO_TALK)
        capture("android-voice-quality-panel", dark, ConnectedLocal(voiceOpen = true), session, quality = quality(VoiceQualitySheet.Panel, session))
    }

    @Test fun qualityPanelDark() = qualityPanel(dark = true)

    @Test fun qualityPanelLight() = qualityPanel(dark = false)

    // Mockup `23-channel-audio`: the "Music" preset for the Music channel, nothing saved yet.
    private fun channelAudio(dark: Boolean) {
        val session = session(TalkMode.PUSH_TO_TALK)
        val sheet = VoiceQualitySheet.ChannelAudio(MOCKUP_MUSIC, loaded = true, draft = ChannelAudioPreset.Music.profile)
        capture("android-channel-audio", dark, ConnectedLocal(), session, quality = quality(sheet, session))
    }

    @Test fun channelAudioDark() = channelAudio(dark = true)

    @Test fun channelAudioLight() = channelAudio(dark = false)

    private fun voiceBar(dark: Boolean, name: String = "android-channels-voice-bar") = capture(name, dark, ConnectedLocal())

    private fun pushToTalk(dark: Boolean, name: String = "android-voice-view-ptt") = capture(name, dark, ConnectedLocal(voiceOpen = true))

    // No mockup exists for the voice activity mode, the muted state and the whisper bar; they
    // are built from the design system.
    private fun voiceActivity(dark: Boolean) {
        runBlocking { repository.loadServers() }
        engine.emit(BridgeEvent.InputLevelChanged(60u))
        capture("android-voice-view-activity", dark, ConnectedLocal(voiceOpen = true), session(TalkMode.VOICE_ACTIVITY))
    }

    // "Always on" (FR-5.120) has no mockup either: the third choice of the switch, the user
    // talking without a button, and the microphone level where the hold-to-talk button is.
    private fun alwaysOn(dark: Boolean, name: String = "android-voice-view-always-on") {
        runBlocking { repository.loadServers() }
        engine.emit(BridgeEvent.InputLevelChanged(60u))
        capture(name, dark, ConnectedLocal(voiceOpen = true), session(TalkMode.CONTINUOUS, selfTalking = true))
    }

    private fun muted(dark: Boolean) = capture(
        "android-voice-view-muted",
        dark,
        ConnectedLocal(voiceOpen = true),
        session(TalkMode.PUSH_TO_TALK, selfMuted = true),
    )

    private fun whisperBar(dark: Boolean) =
        capture("android-whisper-bar", dark, ConnectedLocal(whisperTarget = WhisperTarget.Person(MOCKUP_JONAS)))

    private fun personSheet(dark: Boolean) =
        capture("android-person-sheet-whisper", dark, ConnectedLocal(personSession = MOCKUP_JONAS))

    // The outputs of mockup `04-audio-output`: the voice on the speaker, Bluetooth earbuds
    // connected, no wired headset.
    private val mockupOutputs = OutputState(
        available = listOf(
            AudioOutput("speaker", OutputKind.Speaker, "Speaker"),
            AudioOutput("earpiece", OutputKind.Earpiece, "Earpiece"),
            AudioOutput("buds", OutputKind.Bluetooth, "Lea's Buds"),
        ),
        current = AudioOutput("speaker", OutputKind.Speaker, "Speaker"),
    )

    private fun outputChip(dark: Boolean) =
        capture("android-voice-view-output-chip", dark, ConnectedLocal(voiceOpen = true), output = mockupOutputs)

    private fun audioOutput(dark: Boolean) = capture(
        "android-audio-output",
        dark,
        ConnectedLocal(voiceOpen = true, outputOpen = true),
        output = mockupOutputs,
    )

    // No mockup exists for the first-connect question; it is built from the design system.
    private fun outputQuestion(dark: Boolean) = capture(
        "android-audio-output-first-connect",
        dark,
        ConnectedLocal(),
        output = mockupOutputs.copy(available = mockupOutputs.available.take(2)),
        askOutput = true,
    )

    @Test fun outputChipDark() = outputChip(dark = true)

    @Test fun outputChipLight() = outputChip(dark = false)

    @Test fun audioOutputDark() = audioOutput(dark = true)

    @Test fun audioOutputLight() = audioOutput(dark = false)

    @Test fun outputQuestionDark() = outputQuestion(dark = true)

    @Test fun outputQuestionLight() = outputQuestion(dark = false)

    @Test fun voiceBarDark() = voiceBar(dark = true)

    @Test fun voiceBarLight() = voiceBar(dark = false)

    @Test fun pushToTalkDark() = pushToTalk(dark = true)

    @Test fun pushToTalkLight() = pushToTalk(dark = false)

    @Test fun voiceActivityDark() = voiceActivity(dark = true)

    @Test fun voiceActivityLight() = voiceActivity(dark = false)

    @Test
    fun alwaysOnDark() {
        alwaysOn(dark = true)
        composeRule.onNodeWithTag(VOICE_LEVEL_TEST_TAG).assertExists()
        composeRule.onNodeWithTag(VOICE_HOLD_TEST_TAG).assertDoesNotExist()
    }

    @Test fun alwaysOnLight() = alwaysOn(dark = false)

    @Test
    fun mutedDark() {
        muted(dark = true)
        // The mute button says what it does and, as its state, that the microphone is off.
        composeRule.onNodeWithTag(VOICE_MUTE_TEST_TAG, useUnmergedTree = true)
            .onChildren()
            .filterToOne(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Muted"))
            .assertExists()
    }

    @Test fun mutedLight() = muted(dark = false)

    @Test fun whisperBarDark() = whisperBar(dark = true)

    @Test fun whisperBarLight() = whisperBar(dark = false)

    @Test fun personSheetDark() = personSheet(dark = true)

    @Test fun personSheetLight() = personSheet(dark = false)

    // AC-5.33: the system font size at 200 %, checked for clipped text and by the accessibility checks.
    @Config(fontScale = 2f)
    @Test
    fun voiceBarLargeTextDark() = voiceBar(dark = true, name = "android-large-text-channels-voice-bar")

    @Config(fontScale = 2f)
    @Test
    fun voiceBarLargeTextLight() = voiceBar(dark = false, name = "android-large-text-channels-voice-bar")

    @Config(fontScale = 2f)
    @Test
    fun pushToTalkLargeTextDark() = pushToTalk(dark = true, name = "android-large-text-voice-view-ptt")

    @Config(fontScale = 2f)
    @Test
    fun pushToTalkLargeTextLight() = pushToTalk(dark = false, name = "android-large-text-voice-view-ptt")

    @Config(fontScale = 2f)
    @Test
    fun alwaysOnLargeTextDark() = alwaysOn(dark = true, name = "android-large-text-voice-view-always-on")

    @Config(fontScale = 2f)
    @Test
    fun alwaysOnLargeTextLight() = alwaysOn(dark = false, name = "android-large-text-voice-view-always-on")
}
