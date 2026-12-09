// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.debug

import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.ui.connected.VoiceQualityUi
import app.mumcord.mobile.ui.connected.bitrateSlider
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.ComposeContentTestRule
import androidx.compose.ui.test.onNodeWithTag
import app.mumcord.mobile.bridge.BlockedPerson
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.Conversation
import app.mumcord.mobile.bridge.MessageRequest
import app.mumcord.mobile.bridge.MessageRequests
import app.mumcord.mobile.platform.call.OutputState
import app.mumcord.mobile.session.InMemoryMessageNotificationSettings
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.ui.about.AboutController
import app.mumcord.mobile.ui.chat.ChatClock
import app.mumcord.mobile.ui.chat.ChatController
import app.mumcord.mobile.ui.chat.ChatImageLoader
import app.mumcord.mobile.ui.chat.ChatImageSystem
import app.mumcord.mobile.ui.connected.ChatEnvironment
import app.mumcord.mobile.ui.connected.ConnectedController
import app.mumcord.mobile.ui.connected.MoreController
import app.mumcord.mobile.ui.connected.MoreExtras
import app.mumcord.mobile.ui.connected.MoreLocal
import app.mumcord.mobile.ui.connected.MoreUiState
import app.mumcord.mobile.ui.connected.moreUiState
import app.mumcord.mobile.ui.messages.MessagesController
import app.mumcord.mobile.ui.messages.MessagesLocal
import app.mumcord.mobile.ui.messages.MessagesUiState
import app.mumcord.mobile.ui.messages.messagesUiState
import app.mumcord.mobile.update.AppInfo
import com.github.takahirom.roborazzi.RoborazziOptions
import com.github.takahirom.roborazzi.RoborazziTaskType
import com.github.takahirom.roborazzi.captureRoboImage
import java.io.File
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.flowOf
import org.robolectric.shadows.ShadowLooper

/** The size of the mockups: 390 x 844 dp at two pixels per dp, so the files can be laid over them. */
const val PHONE_QUALIFIERS = "w390dp-h844dp-xhdpi"

private const val SHOT = "screenshot"

// Text edges are drawn slightly differently on other machines.
private const val CHANGE_THRESHOLD = 0.02f

/**
 * Draws [content] and handles the picture as the way the tests were started asks for (see
 * app/build.gradle.kts): a normal test run only draws it into build/outputs/screenshots,
 * `recordScreenshots` writes it to docs/images/screenshots, and `verifyScreenshots` compares it
 * with the file there. Every screen also goes through the accessibility checks ([checkAccessibility]).
 */
fun ComposeContentTestRule.captureScreenshot(name: String, scale: Double = 1.0, content: @Composable () -> Unit) {
    val mode = System.getProperty("mumcord.screenshots.mode") ?: "render"
    val goldens = File(checkNotNull(System.getProperty("mumcord.screenshots.goldens")))
    val output = File(checkNotNull(System.getProperty("mumcord.screenshots.output")))
    setContent {
        Box(Modifier.testTag(SHOT)) { content() }
    }
    // The picture is copied from the window. In a test run with many screenshots the window of
    // some screens was never drawn and the picture came out blank; asking for a redraw and
    // letting the main thread finish it makes every picture reliable.
    val view = (onNodeWithTag(SHOT).fetchSemanticsNode().root as ViewRootForTest).view
    runOnUiThread {
        view.rootView.invalidate()
        view.invalidate()
    }
    waitForIdle()
    ShadowLooper.runUiThreadTasksIncludingDelayedTasks()
    val verify = mode == "verify"
    val target = if (mode == "render") File(output, "$name.png") else File(goldens, "$name.png")
    onNodeWithTag(SHOT).captureRoboImage(
        file = target,
        roborazziOptions = RoborazziOptions(
            taskType = if (verify) RoborazziTaskType.Verify else RoborazziTaskType.Record,
            compareOptions = RoborazziOptions.CompareOptions(
                outputDirectoryPath = output.path,
                changeThreshold = CHANGE_THRESHOLD,
            ),
            recordOptions = RoborazziOptions.RecordOptions(resizeScale = scale),
        ),
    )
    checkAccessibility(name)
}

/** A chat controller for screens that show no chat: nothing is open and nothing is asked for. */
fun screenshotChatController(repository: SessionRepository, scope: CoroutineScope): ChatController =
    ChatController(repository.chat, openChat = flowOf(null), shown = flowOf(false), scope = scope)

/** The day of the mockups' chat, in UTC with a 24 hour clock, and pictures drawn by [loader]. */
fun screenshotChatEnvironment(loader: ChatImageLoader = ChatImageLoader { _, _, _ -> null }): ChatEnvironment =
    ChatEnvironment(
        loader = loader,
        images = ChatImageSystem(pickPhoto = {}, takePhoto = {}),
        clock = ChatClock(ZoneOffset.UTC, MOCKUP_DAY, use24Hour = true, locale = Locale.US),
    )

val MOCKUP_DAY: LocalDate = LocalDate.of(2026, 5, 4)

/** The Messages tab for screenshots: its actions are never called, its state is made from what a test passes. */
class ScreenshotMessages(repository: SessionRepository, connected: ConnectedController, scope: CoroutineScope) {
    val actions = MessagesController(repository, connected, scope)
    val conversationActions = screenshotChatController(repository, scope)

    fun state(
        session: SessionState,
        local: MessagesLocal = MessagesLocal(),
        conversations: List<Conversation> = emptyList(),
        requests: List<MessageRequest> = emptyList(),
        blocked: List<BlockedPerson> = emptyList(),
        unread: Map<ChatId, Int> = emptyMap(),
        notificationsGranted: Boolean = true,
    ): MessagesUiState = checkNotNull(
        messagesUiState(
            session,
            local,
            conversations,
            MessageRequests(incoming = requests, sent = emptyList()),
            blocked,
            unread,
            notificationsGranted,
        ),
    )
}

/** The versions the screenshots show: the mockup's app version and an engine pin. */
val SCREENSHOT_APP_INFO = AppInfo(appVersion = "0.8.0", engineVersion = "0.8.0 (6d2ac79e)", debuggable = false)

/** The voice settings of mockup `21-voice-quality`: 96 of at most 128 kbit/s, 72 sent now. */
val SCREENSHOT_VOICE_QUALITY = VoiceQualityUi(
    noiseSuppression = NoiseSuppression.STANDARD,
    bitrate = bitrateSlider(96u, 128u),
    musicQuality = false,
    lowLatency = false,
    sendingNowKbps = 72u,
    warnSpeaker = false,
    warnMobileData = false,
)

/** The More tab for screenshots: its actions are never called, its state is made from what a test passes. */
class ScreenshotMore(repository: SessionRepository, connected: ConnectedController, scope: CoroutineScope) {
    val actions = MoreController(
        repository,
        connected,
        InMemoryMessageNotificationSettings(),
        scope,
        AboutController(SCREENSHOT_APP_INFO, updates = null, repository, notices = { "" }, scope),
    )

    fun state(
        session: SessionState,
        local: MoreLocal = MoreLocal(),
        output: OutputState = OutputState(),
        senderOnly: Boolean = false,
        extras: MoreExtras = MoreExtras(),
        languageChoice: Boolean = false,
        fromServerList: Boolean = false,
        voiceQuality: VoiceQualityUi? = SCREENSHOT_VOICE_QUALITY,
    ): MoreUiState = checkNotNull(
        moreUiState(session, local, "Nordlicht", output, senderOnly, extras, languageChoice, fromServerList, voiceQuality),
    )
}
