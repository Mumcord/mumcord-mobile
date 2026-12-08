// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.espresso.Espresso
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.mockupVoiceServer
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.about.ABOUT_SCREEN_TEST_TAG
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.connect.LocalNetworkSystem
import app.mumcord.mobile.ui.connected.FakeMicrophoneAccess
import app.mumcord.mobile.ui.connected.MORE_ABOUT_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_ACTIVITY_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_BLOCKED_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_DISCONNECT_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_IDENTITIES_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_SETTINGS_TEST_TAG
import app.mumcord.mobile.ui.connected.MORE_THEMES_TEST_TAG
import app.mumcord.mobile.ui.connected.MicrophoneSystem
import app.mumcord.mobile.ui.connected.SETTINGS_IDLE_TEST_TAG
import app.mumcord.mobile.ui.connected.SETTINGS_LEVEL_TEST_TAG
import app.mumcord.mobile.ui.connected.SETTINGS_SCREEN_TEST_TAG
import app.mumcord.mobile.ui.identities.IDENTITY_CARD_TEST_TAG
import app.mumcord.mobile.ui.servers.SERVER_ROW_TEST_TAG
import app.mumcord.mobile.ui.servers.SERVER_SETTINGS_TEST_TAG
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * The server list's settings icon (issue #52) on a device against a fake engine: the More
 * screen without a connection, its settings, identities and About, and the way back.
 */
class ServerListMoreUiFlowTest {
    @get:Rule
    val compose = createComposeRule()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private lateinit var engine: FakeEngine

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @After
    fun tearDown() = scope.cancel()

    private fun start() {
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, mockupVoiceServer(), servers = listOf(savedServer(1, "Nordlicht"))).also { engine = it }
            },
            scope = scope,
            engineDispatcher = Dispatchers.IO,
            log = {},
        )
        runBlocking { repository.loadServers() }
        val viewModel = AppViewModel(repository, DoneSetup, FakeLocalNetworkGateway(), FakeMicrophoneAccess())
        compose.setContent {
            MumcordTheme {
                AppRoute(
                    viewModel,
                    LocalNetworkSystem(ask = {}, openSettings = {}),
                    MicrophoneSystem(ask = {}, openSettings = {}),
                )
            }
        }
    }

    private fun shown(tag: String) = compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()

    private fun await(condition: () -> Boolean) = compose.waitUntil(TIMEOUT_MILLIS, condition)

    private fun openMore() {
        await { shown(SERVER_ROW_TEST_TAG) }
        // TalkBack reads the icon as "Settings", as VoiceOver does on iOS.
        compose.onNodeWithContentDescription("Settings").performClick()
        await { shown(MORE_SETTINGS_TEST_TAG) }
    }

    @Test
    fun theMoreScreenShowsOnlyWhatWorksWithoutAServerAndItsBackButtonLeadsToTheList() {
        start()
        openMore()
        for (tag in listOf(MORE_IDENTITIES_TEST_TAG, MORE_THEMES_TEST_TAG, MORE_SETTINGS_TEST_TAG, MORE_ABOUT_TEST_TAG)) {
            assertTrue("$tag is shown", shown(tag))
        }
        for (tag in listOf(MORE_ACTIVITY_TEST_TAG, MORE_BLOCKED_TEST_TAG, MORE_DISCONNECT_TEST_TAG)) {
            assertTrue("$tag belongs to a connection", !shown(tag))
        }

        compose.onNodeWithContentDescription("Back to the server list").performClick()
        await { shown(SERVER_SETTINGS_TEST_TAG) }
    }

    @Test
    fun aSettingIsSavedWithoutAConnectionAndSystemBackClosesPageThenScreen() {
        start()
        openMore()
        compose.onNodeWithTag(MORE_SETTINGS_TEST_TAG).performClick()
        await { shown(SETTINGS_SCREEN_TEST_TAG) }
        assertTrue("The level only moves while the voice runs", !shown(SETTINGS_LEVEL_TEST_TAG))
        compose.onNodeWithTag(SETTINGS_IDLE_TEST_TAG).performScrollTo().performClick()
        await { engine.mobileSettings().idleDisconnect }

        Espresso.pressBack()
        await { shown(MORE_SETTINGS_TEST_TAG) }
        Espresso.pressBack()
        await { shown(SERVER_SETTINGS_TEST_TAG) }
    }

    @Test
    fun theIdentitiesAndAboutOpenAndCloseBackToTheMoreScreen() {
        start()
        openMore()
        compose.onNodeWithTag(MORE_IDENTITIES_TEST_TAG).performClick()
        await { shown(IDENTITY_CARD_TEST_TAG) }
        Espresso.pressBack()
        await { shown(MORE_ABOUT_TEST_TAG) }

        compose.onNodeWithTag(MORE_ABOUT_TEST_TAG).performScrollTo().performClick()
        await { shown(ABOUT_SCREEN_TEST_TAG) }
        Espresso.pressBack()
        await { shown(MORE_ABOUT_TEST_TAG) }
    }

    private companion object {
        const val TIMEOUT_MILLIS = 10_000L
    }
}
