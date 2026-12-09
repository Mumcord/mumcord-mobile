// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.debug

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.EditOffer
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.session.FAKE_APP_SETTINGS
import app.mumcord.mobile.session.FAKE_EMOJI
import app.mumcord.mobile.session.FakeEmojiData
import app.mumcord.mobile.session.MOCKUP_ANNA
import app.mumcord.mobile.session.MOCKUP_BEN
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.MOCKUP_MIRA
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.chatMessage
import app.mumcord.mobile.session.fold
import app.mumcord.mobile.session.messageContent
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.reaction
import app.mumcord.mobile.ui.chat.ChatLocal
import app.mumcord.mobile.ui.chat.ChatOverlays
import app.mumcord.mobile.ui.chat.EditAction
import app.mumcord.mobile.ui.chat.EmojiLocal
import app.mumcord.mobile.ui.chat.EmojiPickerLocal
import app.mumcord.mobile.ui.chat.MessageActions
import app.mumcord.mobile.ui.chat.chatUiState
import app.mumcord.mobile.ui.connected.ConnectedController
import app.mumcord.mobile.ui.connected.ConnectedLocal
import app.mumcord.mobile.ui.connected.ConnectedShell
import app.mumcord.mobile.ui.connected.ConnectedTab
import app.mumcord.mobile.ui.connected.connectedUiState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.ZoneOffset

/**
 * Reactions and the emoji picker (FR-5.122, FR-5.123) in both themes: the chips under messages,
 * the quick row in the message actions, the picker, and "View reactions". No mockup exists;
 * they follow the desktop's mockups of spec 27 in the phone's design system.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE_QUALIFIERS)
class ReactionsScreenshotTest {
    @get:Rule
    val composeRule = createComposeRule()

    private val top = WindowInsets(top = 47.dp)
    private val bottom = WindowInsets(bottom = 34.dp)
    private val scope = CoroutineScope(Dispatchers.Unconfined)
    private val repository = SessionRepository({ error("no engine in screenshots") }, scope, Dispatchers.Unconfined, log = {})
    private val actions = ConnectedController(repository, scope)
    private val chatActions = screenshotChatController(repository, scope)
    private val messagesTab = ScreenshotMessages(repository, actions, scope)
    private val more = ScreenshotMore(repository, actions, scope)
    private val lobby = ChatId.Channel(MOCKUP_LOBBY)

    private val session = listOf(
        BridgeEvent.ConnectionChanged(ConnectionState.Connected),
        BridgeEvent.ServerSynced(mockupServer()),
        BridgeEvent.AppSettingsChanged(FAKE_APP_SETTINGS),
    ).fold(SessionState()) { state, event -> state.fold(event) }

    private fun at(minute: Int): Long = MOCKUP_DAY.atTime(18, minute).toInstant(ZoneOffset.UTC).toEpochMilli()

    private val names = (FAKE_EMOJI.map { it.emoji } + "👍🏽").associateWith { FakeEmojiData.name(it, "en") }

    private val messages = listOf(
        chatMessage("m1", lobby, "Anna", MOCKUP_ANNA, sentAtMs = at(42), content = messageContent("We won the raid! 🎉"))
            .copy(
                reactions = listOf(
                    reaction("🎉", count = 4, own = true, names = listOf("Lea", "Ben", "Mira", "Jonas")),
                    reaction("👍🏽", count = 2, names = listOf("Ben", "Mira")),
                    reaction("😂", count = 1, names = listOf("Jonas")),
                ),
            ),
        chatMessage("m2", lobby, "Ben", MOCKUP_BEN, sentAtMs = at(44), content = messageContent("Pizza afterwards?"))
            .copy(reactions = FAKE_EMOJI.take(13).map { reaction(it.emoji) }),
        chatMessage(
            "m3",
            lobby,
            "Lea",
            own = true,
            sentAtMs = at(46),
            content = messageContent("I'll order."),
            edit = EditOffer.Text("I'll order."),
        ),
        chatMessage("m4", lobby, "Mira", MOCKUP_MIRA, sentAtMs = at(47), content = messageContent("Count me in.")),
    )

    private val emoji = EmojiLocal(
        catalog = FakeEmojiData.catalog("en"),
        language = "en",
        quick = FAKE_EMOJI.take(6),
        recent = listOf(FAKE_EMOJI[11], FAKE_EMOJI[0], FAKE_EMOJI[12]),
        toneNames = FakeEmojiData.toneNames("en"),
        names = names,
    )

    private val chat = ChatLocal(chat = lobby, messages = messages, emoji = emoji)

    @After
    fun tearDown() = scope.cancel()

    private fun capture(name: String, dark: Boolean, local: ChatLocal, session: SessionState = this.session) =
        composeRule.captureScreenshot("$name-${if (dark) "dark" else "light"}") {
            val state = checkNotNull(connectedUiState(session, ConnectedLocal(tab = ConnectedTab.Chat), "Nordlicht"))
            val chatState = checkNotNull(chatUiState(session, local, "Nordlicht", ZoneOffset.UTC))
            val environment = screenshotChatEnvironment()
            MumcordTheme(darkTheme = dark) {
                Box(Modifier.fillMaxSize()) {
                    ConnectedShell(
                        state,
                        actions,
                        onDisconnect = {},
                        onMicrophone = {},
                        chat = chatState,
                        chatBadge = 0,
                        chatActions = chatActions,
                        chatEnvironment = environment,
                        messages = messagesTab.state(session),
                        messagesActions = messagesTab.actions,
                        conversation = null,
                        conversationActions = messagesTab.conversationActions,
                        more = more.state(session),
                        moreActions = more.actions,
                        onNotificationSettings = {},
                        onIdentities = {},
                        topInsets = top,
                        bottomInsets = bottom,
                    )
                    ChatOverlays(chatState, chatActions, environment.loader, environment.images, top, bottom)
                }
            }
        }

    private fun chips(dark: Boolean) = capture("android-reactions-chips", dark, chat)

    private fun quickRow(dark: Boolean) =
        capture("android-reactions-quick-row", dark, chat.copy(actions = MessageActions("m1", EditAction.Hidden)))

    private fun picker(dark: Boolean) = capture(
        "android-reactions-picker",
        dark,
        chat.copy(picker = EmojiPickerLocal("m4")),
        session.copy(appSettings = FAKE_APP_SETTINGS.copy(emojiSkinTone = 3u)),
    )

    private fun pickerSearch(dark: Boolean) = capture(
        "android-reactions-picker-search",
        dark,
        chat.copy(picker = EmojiPickerLocal("m4", query = "fa", results = FAKE_EMOJI.filter { "face" in it.name })),
    )

    private fun whoReacted(dark: Boolean) = capture("android-reactions-who", dark, chat.copy(reactionsOf = "m1"))

    @Test fun chipsDark() = chips(dark = true)

    @Test fun chipsLight() = chips(dark = false)

    @Test fun quickRowDark() = quickRow(dark = true)

    @Test fun quickRowLight() = quickRow(dark = false)

    @Test fun pickerDark() = picker(dark = true)

    @Test fun pickerLight() = picker(dark = false)

    @Test fun pickerSearchDark() = pickerSearch(dark = true)

    @Test fun pickerSearchLight() = pickerSearch(dark = false)

    @Test fun whoReactedDark() = whoReacted(dark = true)

    @Test fun whoReactedLight() = whoReacted(dark = false)
}
