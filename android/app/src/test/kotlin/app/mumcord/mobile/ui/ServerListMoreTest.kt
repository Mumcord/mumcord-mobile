// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui

import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.ServerState
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.channel
import app.mumcord.mobile.session.person
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.connected.FakeMicrophoneAccess
import app.mumcord.mobile.ui.connected.MorePage
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test

/** The server list's settings icon: the More screen without a connection (issue #52). */
@OptIn(ExperimentalCoroutinesApi::class)
class ServerListMoreTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val server = ServerState(
        selfSession = 10u,
        channels = listOf(channel(0u, "Root")),
        people = listOf(person(10u, "Me", channelId = 0u)),
    )

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    private suspend fun TestScope.viewModel(): AppViewModel {
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, server, servers = listOf(savedServer(1, "Nordlicht"))).also { engine = it }
            },
            scope = backgroundScope,
            engineDispatcher = dispatcher,
            log = {},
        )
        repository.loadServers()
        return AppViewModel(repository, DoneSetup, FakeLocalNetworkGateway(), FakeMicrophoneAccess()).also { viewModel ->
            // The states are only kept up to date while somebody watches them, as a screen would.
            backgroundScope.launch { viewModel.uiState.collect() }
            backgroundScope.launch { viewModel.moreState.collect() }
            runCurrent()
        }
    }

    private val AppViewModel.screen get() = uiState.value.screen

    private val AppViewModel.moreUi get() = moreState.value

    @Test
    fun theSettingsIconOpensTheMoreScreenWithOnlyWhatWorksWithoutAServer() = runTest(dispatcher) {
        val viewModel = viewModel()
        assertEquals(AppScreen.ServerList, viewModel.screen)
        assertNull("No More screen while neither is shown", viewModel.moreUi)

        viewModel.toggleEditing()
        viewModel.openMore()
        runCurrent()

        assertEquals(AppScreen.More, viewModel.screen)
        assertFalse("Editing the list ends", viewModel.uiState.value.editing)
        val more = checkNotNull(viewModel.moreUi)
        assertEquals(MorePage.Main, more.page)
        assertFalse("Without a connection", more.connected)
        assertNull("The profile lives on the server", more.profile)
    }

    @Test
    fun theSettingsWorkWithoutAConnectionButLeaveOutTheMicrophoneLevelAndTheOutput() = runTest(dispatcher) {
        val viewModel = viewModel()
        viewModel.openMore()
        viewModel.more.openSettings()
        // What the app does while the settings are on screen.
        backgroundScope.launch { viewModel.voiceQuality.watch() }
        runCurrent()

        val settings = checkNotNull(viewModel.moreUi?.settings)
        assertFalse("The level only moves while the voice runs", settings.connected)
        assertFalse("The outputs are only known while the voice runs", settings.hasEarpiece)
        assertEquals("Read from the engine", NoiseSuppression.STANDARD, settings.voiceQuality?.noiseSuppression)
        assertNull("No server: nothing is being sent", settings.voiceQuality?.sendingNowKbps)

        viewModel.more.changeMobile { it.copy(idleDisconnect = true) }
        runCurrent()
        assertEquals(true, engine.mobileSettings.idleDisconnect)
        assertEquals("Saved at once, also without a server", true, viewModel.moreUi?.settings?.mobile?.idleDisconnect)
    }

    @Test
    fun backClosesTheOpenPageFirstThenTheScreen() = runTest(dispatcher) {
        val viewModel = viewModel()
        viewModel.openMore()
        viewModel.more.openAbout()
        viewModel.more.openLicences()
        runCurrent()
        assertEquals(MorePage.Licences, viewModel.moreUi?.page)

        viewModel.more.back()
        runCurrent()
        assertEquals(MorePage.About, viewModel.moreUi?.page)
        viewModel.more.back()
        runCurrent()
        assertEquals(MorePage.Main, viewModel.moreUi?.page)

        viewModel.closeMore()
        runCurrent()
        assertEquals(AppScreen.ServerList, viewModel.screen)
        assertNull(viewModel.moreUi)
    }

    @Test
    fun theIdentitiesOpenOverTheMoreScreenAndCloseBackToIt() = runTest(dispatcher) {
        val viewModel = viewModel()
        viewModel.openMore()
        viewModel.identities.open()
        runCurrent()
        assertEquals(AppScreen.Identities, viewModel.screen)

        viewModel.identities.close()
        runCurrent()
        assertEquals(AppScreen.More, viewModel.screen)
    }

    @Test
    fun theThemesOpenWithoutAConnection() = runTest(dispatcher) {
        val viewModel = viewModel()
        viewModel.openMore()
        viewModel.more.openThemes()
        runCurrent()
        assertNotNull(viewModel.moreUi?.themes)
    }

    @Test
    fun aConnectionClosesTheMoreScreenAndItsEndLeadsBackToTheServerList() = runTest(dispatcher) {
        val viewModel = viewModel()
        viewModel.openMore()
        runCurrent()

        // A connection can start from elsewhere, a link for one.
        viewModel.connect(1)
        runCurrent()
        assertEquals(AppScreen.Channels, viewModel.screen)
        assertEquals("The More tab of the connection", true, viewModel.moreUi?.connected)

        viewModel.disconnect()
        runCurrent()
        assertEquals(AppScreen.ServerList, viewModel.screen)
    }
}
