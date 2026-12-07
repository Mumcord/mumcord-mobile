// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.debug

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.bridge.RecentPackets
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.session.AVAILABLE_RELAY
import app.mumcord.mobile.session.MOCKUP_JONAS
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.fold
import app.mumcord.mobile.session.mockupConnection
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.mockupServerInfo
import app.mumcord.mobile.ui.connected.ConnectedController
import app.mumcord.mobile.ui.connected.ConnectedLocal
import app.mumcord.mobile.ui.connected.ConnectedSheetHost
import app.mumcord.mobile.ui.connected.ConnectedShell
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

/**
 * The server menu, the server info and a person's connection info (FR-5.134, no mockup), on the
 * server of mockup `02-channels`: the server info with a relay and Mumbot, and Jonas's figures
 * from a Mumble 1.6 server with its recent window.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE_QUALIFIERS)
class ServerInfoScreenshotTest {
    @get:Rule
    val composeRule = createComposeRule()

    private val top = WindowInsets(top = 47.dp)
    private val bottom = WindowInsets(bottom = 34.dp)
    private val scope = CoroutineScope(Dispatchers.Unconfined)

    // Nothing is tapped in a screenshot, so the engine is never asked for.
    private val repository = SessionRepository({ error("no engine in screenshots") }, scope, Dispatchers.Unconfined, log = {})
    private val actions = ConnectedController(repository, scope)
    private val chatActions = screenshotChatController(repository, scope)
    private val messages = ScreenshotMessages(repository, actions, scope)
    private val more = ScreenshotMore(repository, actions, scope)

    private val recent = RecentPackets(windowSecs = 300u, lossPermille = 31u, latePermille = 4u)

    private val session = listOf(
        BridgeEvent.ConnectionChanged(ConnectionState.Connected),
        BridgeEvent.ServerSynced(mockupServer()),
        BridgeEvent.PersonConnectionChanged(mockupConnection(MOCKUP_JONAS, recent)),
    ).fold(SessionState()) { state, event -> state.fold(event) }

    @After
    fun tearDown() = scope.cancel()

    private fun capture(name: String, dark: Boolean, local: ConnectedLocal) =
        composeRule.captureScreenshot("android-$name-${if (dark) "dark" else "light"}") {
            val state = checkNotNull(connectedUiState(session, local, "Nordlicht"))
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
                    )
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

    private val menu = ConnectedLocal(serverMenuOpen = true)
    private val info = ConnectedLocal(serverInfoOpen = true, serverInfo = mockupServerInfo(AVAILABLE_RELAY))
    private val connection = ConnectedLocal(personSession = MOCKUP_JONAS, connectionInfoOpen = true)

    @Test fun serverMenuDark() = capture("server-menu", dark = true, menu)

    @Test fun serverMenuLight() = capture("server-menu", dark = false, menu)

    @Test fun serverInfoDark() = capture("server-info", dark = true, info)

    @Test fun serverInfoLight() = capture("server-info", dark = false, info)

    @Test fun connectionInfoDark() = capture("connection-info", dark = true, connection)

    @Test fun connectionInfoLight() = capture("connection-info", dark = false, connection)
}
