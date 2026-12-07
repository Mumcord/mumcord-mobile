// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.platform.network.NetworkMonitor
import app.mumcord.mobile.platform.network.NetworkStatus
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Mobile data and network changes (FR-5.26, FR-5.40, FR-5.41; AC-5.13): the rules as values,
 * then the session against the fake engine with a network the test plays.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class NetworkSessionTest {
    private val wifi = NetworkStatus(id = 1, validated = true, metered = false)
    private val mobile = NetworkStatus(id = 2, validated = true, metered = true)
    private val defaults = FAKE_MOBILE_SETTINGS
    private val reconnecting = ConnectionPhase.Reconnecting(attempt = 3, maxAttempts = 10)

    // ----- the rules -----

    @Test
    fun imagesAndGifsAreAlwaysLoadedOnWifiAndOnMobileDataAsTheSwitchSays() {
        val off = defaults.copy(mobileDataLoadMedia = false)

        assertTrue(loadMedia(wifi, off))
        assertFalse(loadMedia(mobile, off))
        assertTrue("On by default", loadMedia(mobile, defaults))
        assertTrue("And while the settings are unread", loadMedia(mobile, null))
        assertFalse("Without a network nothing is loaded when the switch is off", loadMedia(NetworkStatus.None, off))
    }

    @Test
    fun streamsStartByThemselvesOnWifiAndOnMobileDataOnlyWithTheSwitch() {
        assertTrue(autoplayStreams(wifi, defaults))
        assertFalse("Off by default", autoplayStreams(mobile, defaults))
        assertFalse(autoplayStreams(mobile, null))
        assertTrue(autoplayStreams(mobile, defaults.copy(mobileDataAutoplayStreams = true)))
    }

    @Test
    fun theVoiceBitrateIsLimitedTo24OnlyOnAMeteredNetworkWithTheSwitchOn() {
        val reduced = defaults.copy(mobileDataReducedVoice = true)

        assertEquals(24u, bitrateLimitKbps(mobile, reduced))
        assertNull(bitrateLimitKbps(wifi, reduced))
        assertNull("Off by default", bitrateLimitKbps(mobile, defaults))
        assertNull(bitrateLimitKbps(mobile, null))
    }

    @Test
    fun meteredIsWhatTheNetworkSaysNotItsKind() {
        val hotspot = NetworkStatus(id = 3, validated = true, metered = true)

        assertEquals(24u, bitrateLimitKbps(hotspot, defaults.copy(mobileDataReducedVoice = true)))
        assertFalse(loadMedia(hotspot, defaults.copy(mobileDataLoadMedia = false)))
    }

    @Test
    fun aNetworkThatAppearsWhileTheEngineWaitsLongReconnectsAtOnce() {
        assertTrue("Back from no network", reconnectsNow(NetworkStatus.None, wifi, reconnecting))
        assertTrue("From Wi-Fi to mobile data", reconnectsNow(wifi, mobile, reconnecting))
        assertTrue(
            "A network that has just been checked to work",
            reconnectsNow(wifi.copy(validated = false), wifi, reconnecting),
        )
    }

    @Test
    fun theFirstAttemptsAreLeftToTheEngine() {
        val early = ConnectionPhase.Reconnecting(attempt = 2, maxAttempts = 10)

        assertFalse(reconnectsNow(wifi, mobile, early))
    }

    @Test
    fun nothingIsStartedWithoutAReasonOrASecondTime() {
        assertFalse("Still connected", reconnectsNow(wifi, mobile, ConnectionPhase.Connected))
        assertFalse("Not connected at all", reconnectsNow(wifi, mobile, ConnectionPhase.Idle))
        assertFalse("The same network as before", reconnectsNow(wifi, wifi, reconnecting))
        assertFalse("The network went away", reconnectsNow(wifi, NetworkStatus.None, reconnecting))
        assertFalse("Not checked to work yet", reconnectsNow(wifi, mobile.copy(validated = false), reconnecting))
    }

    // ----- with a session -----

    private class FakeNetwork(initial: NetworkStatus) : NetworkMonitor {
        override val status = MutableStateFlow(initial)
    }

    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val network = FakeNetwork(wifi)

    private suspend fun TestScope.repository(): SessionRepository = SessionRepository(
        engineFactory = { listener ->
            FakeEngine(listener, mockupVoiceServer(), servers = listOf(savedServer(1, "Nordlicht"))).also { engine = it }
        },
        scope = backgroundScope,
        engineDispatcher = dispatcher,
        log = {},
    ).also { it.loadServers() }

    private suspend fun TestScope.connected(): SessionRepository = repository().also {
        it.connectServer(1, password = null, channelPath = emptyList())
        runCurrent()
    }

    /** What the engine says after it lost the server and failed to get back twice. */
    private fun TestScope.loseTheServer() {
        engine.emit(BridgeEvent.ConnectionChanged(ConnectionState.Reconnecting(3u, 10u, 4u)))
        runCurrent()
    }

    @Test
    fun theLimitIsSetWithTheSessionAndFollowsTheNetworkAndTheSwitch() = runTest(dispatcher) {
        val repository = repository()
        repository.updateMobileSettings { it.copy(mobileDataReducedVoice = true) }
        NetworkSession(repository, network, backgroundScope)
        runCurrent()
        assertNull("Wi-Fi", engine.bitrateLimitKbps)

        network.status.value = mobile
        runCurrent()
        assertEquals(24u, engine.bitrateLimitKbps)

        // The engine forgets the limit when it starts; a connection sets it again.
        engine.forgetBitrateLimit()
        repository.connectServer(1, password = null, channelPath = emptyList())
        runCurrent()
        assertEquals(24u, engine.bitrateLimitKbps)

        repository.updateMobileSettings { it.copy(mobileDataReducedVoice = false) }
        runCurrent()
        assertNull(engine.bitrateLimitKbps)

        repository.updateMobileSettings { it.copy(mobileDataReducedVoice = true) }
        runCurrent()
        network.status.value = wifi
        runCurrent()
        assertNull("Back on Wi-Fi", engine.bitrateLimitKbps)
        assertEquals(null, repository.voiceSettings()?.bitrateLimitKbps)
    }

    @Test
    fun onlyAReconnectingSessionAsksTheEngineToGetBackInAtOnce() = runTest(dispatcher) {
        val repository = connected()

        repository.reconnectNow()
        runCurrent()
        assertEquals("Connected: left to the engine", 0, engine.reconnectNowCalls)

        loseTheServer()
        repository.reconnectNow()
        runCurrent()
        assertEquals(1, engine.reconnectNowCalls)
        assertEquals("The engine gets back in itself: no new connection", 1, engine.connectCalls.size)
        assertEquals(0, engine.disconnects)
        assertEquals("Still shown as reconnecting", reconnecting, repository.state.value.phase)

        repository.disconnect()
        runCurrent()
        repository.reconnectNow()
        runCurrent()
        assertEquals("Not after leaving", 1, engine.reconnectNowCalls)
    }

    @Test
    fun aNetworkThatComesBackWhileTheEngineWaitsGetsTheSessionBackAtOnce() = runTest(dispatcher) {
        val repository = connected()
        NetworkSession(repository, network, backgroundScope)
        runCurrent()

        network.status.value = NetworkStatus.None
        runCurrent()
        loseTheServer()
        assertEquals("Nothing to do without a network", 0, engine.reconnectNowCalls)

        network.status.value = mobile
        runCurrent()

        assertEquals(1, engine.reconnectNowCalls)
        assertEquals("The engine gets back in itself", 1, engine.connectCalls.size)
    }

    @Test
    fun aNetworkChangeWhileConnectedIsLeftToTheEngine() = runTest(dispatcher) {
        val repository = connected()
        NetworkSession(repository, network, backgroundScope)
        runCurrent()

        network.status.value = mobile
        runCurrent()

        assertEquals(0, engine.reconnectNowCalls)
        assertEquals(1, engine.connectCalls.size)
        assertEquals(0, engine.disconnects)
    }
}
