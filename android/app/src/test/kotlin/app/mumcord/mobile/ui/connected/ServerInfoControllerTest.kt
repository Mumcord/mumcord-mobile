// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.BridgeException
import app.mumcord.mobile.bridge.RecentPackets
import app.mumcord.mobile.session.AVAILABLE_RELAY
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.MOCKUP_JONAS
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.mockupConnection
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.mockupServerInfo
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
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
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The server menu, the server info and a person's connection info (FR-5.134) against the fake engine. */
@OptIn(ExperimentalCoroutinesApi::class)
class ServerInfoControllerTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun TestScope.connected(): AppViewModel {
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, mockupServer(), servers = listOf(savedServer(1, "Nordlicht")))
                    .also { it.serverInfoAnswer = mockupServerInfo() }
                    .also { engine = it }
            },
            scope = backgroundScope,
            engineDispatcher = dispatcher,
            log = {},
        )
        return AppViewModel(repository, DoneSetup, FakeLocalNetworkGateway(), FakeMicrophoneAccess()).also { viewModel ->
            backgroundScope.launch { viewModel.uiState.collect() }
            runCurrent()
            viewModel.connect(1)
            runCurrent()
        }
    }

    private val AppViewModel.sheet get() = uiState.value.connected?.sheet

    @Test
    fun theServerMenuOpensTheServerInfoWhichIsReadAsItOpens() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.connected.openServerMenu()
        runCurrent()
        assertEquals(ConnectedSheet.ServerMenu("Nordlicht"), viewModel.sheet)
        assertEquals(0, engine.serverInfoReads)

        viewModel.connected.openServerInfo()
        runCurrent()
        val sheet = viewModel.sheet as ConnectedSheet.ServerInfoSheet
        assertEquals(serverInfoSections("Nordlicht", mockupServerInfo()), sheet.sections)
        assertEquals(1, engine.serverInfoReads)

        viewModel.connected.dismissSheet()
        runCurrent()
        assertNull(viewModel.sheet)
    }

    @Test
    fun anOpenServerInfoIsReadAgainWhenTheRelayChanges() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.connected.openServerMenu()
        viewModel.connected.openServerInfo()
        runCurrent()
        engine.serverInfoAnswer = mockupServerInfo(AVAILABLE_RELAY)
        engine.emit(BridgeEvent.ServerInfoChanged)
        runCurrent()
        val sheet = viewModel.sheet as ConnectedSheet.ServerInfoSheet
        assertTrue(ServerInfoRow.MumpeerVersion("0.9.2") in sheet.sections!!.server)
        assertEquals(2, engine.serverInfoReads)

        // Closed, it is not read any more.
        viewModel.connected.dismissSheet()
        engine.emit(BridgeEvent.ServerInfoChanged)
        runCurrent()
        assertEquals(2, engine.serverInfoReads)
    }

    @Test
    fun aFailedReadClosesTheServerInfoAndSaysSo() = runTest(dispatcher) {
        val viewModel = connected()
        engine.serverInfoFailure = BridgeException.NotConnected("gone")
        viewModel.connected.openServerMenu()
        viewModel.connected.openServerInfo()
        runCurrent()
        assertNull(viewModel.sheet)
        assertTrue(viewModel.uiState.value.session.denied != null)
    }

    @Test
    fun theConnectionInfoWatchesThePersonWhileItIsOpen() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.connected.openPerson(MOCKUP_JONAS)
        viewModel.connected.openConnectionInfo()
        runCurrent()
        assertEquals(ConnectedSheet.ConnectionInfo("Jonas", rows = null), viewModel.sheet)
        assertEquals(listOf<UInt?>(MOCKUP_JONAS), engine.connectionWatches)

        val recent = RecentPackets(windowSecs = 300u, lossPermille = 30u, latePermille = 0u)
        engine.emit(BridgeEvent.PersonConnectionChanged(mockupConnection(MOCKUP_JONAS, recent)))
        runCurrent()
        val sheet = viewModel.sheet as ConnectedSheet.ConnectionInfo
        assertEquals(connectionRows(mockupConnection(MOCKUP_JONAS, recent)), sheet.rows)

        // Back goes to the person sheet, and the server is no longer asked.
        viewModel.connected.dismissSheet()
        runCurrent()
        assertTrue(viewModel.sheet is ConnectedSheet.PersonSheet)
        assertEquals(listOf(MOCKUP_JONAS, null), engine.connectionWatches)
    }

    @Test
    fun theWatchEndsWhenAnotherTabIsShown() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.connected.openPerson(MOCKUP_JONAS)
        viewModel.connected.openConnectionInfo()
        runCurrent()
        viewModel.connected.showTab(ConnectedTab.Messages)
        runCurrent()
        assertNull(viewModel.sheet)
        assertEquals(listOf(MOCKUP_JONAS, null), engine.connectionWatches)
    }
}
