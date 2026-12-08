// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.PersonConnection
import app.mumcord.mobile.bridge.RecentPackets
import app.mumcord.mobile.bridge.RelayState
import app.mumcord.mobile.bridge.ServerRelay
import app.mumcord.mobile.bridge.VoiceTransport
import app.mumcord.mobile.session.AVAILABLE_RELAY
import app.mumcord.mobile.session.NO_RELAY
import app.mumcord.mobile.session.mockupConnection
import app.mumcord.mobile.session.mockupServerInfo
import org.junit.Assert.assertEquals
import org.junit.Test

/** Which rows the server info and the connection info show (FR-5.134, AC-5.54). */
class ServerInfoStateTest {
    @Test
    fun aServerWithoutARelayHasNoMumpeerVersionRow() {
        val sections = serverInfoSections("Nordlicht", serverInfo(relay = NO_RELAY))
        assertEquals(
            listOf(
                ServerInfoRow.Name("Nordlicht"),
                ServerInfoRow.Address("voice.nordlicht.example:64738"),
                ServerInfoRow.Version("1.5.735"),
                ServerInfoRow.OperatingSystem("Linux"),
                ServerInfoRow.Mumbot(emptyList()),
                ServerInfoRow.Relay(RelayState.NONE, null),
            ),
            sections.server,
        )
        assertEquals(
            listOf(
                ServerInfoRow.CertificateStatus(trusted = true),
                ServerInfoRow.CertificateIssuer("R11"),
                ServerInfoRow.CertificateValid("2026-10-01", "2026-12-30"),
                ServerInfoRow.CertificateFingerprint(mockupServerInfo().certificate.fingerprint),
            ),
            sections.certificate,
        )
    }

    @Test
    fun anAvailableRelayShowsItsVersionMumbotAndWhatItAllows() {
        assertEquals(
            listOf(
                ServerInfoRow.Mumbot(listOf("relaybot")),
                ServerInfoRow.MumbotVersion("0.6.0"),
                ServerInfoRow.Relay(RelayState.AVAILABLE, "relay.nordlicht.example"),
                ServerInfoRow.MumpeerVersion("0.9.2"),
                ServerInfoRow.RelayAllows(AVAILABLE_RELAY.uses),
            ),
            serverInfoSections("Nordlicht", serverInfo(AVAILABLE_RELAY)).server.drop(4),
        )
    }

    @Test
    fun aRelayThatReportsNoVersionKeepsItsRowEmpty() {
        val relay = NO_RELAY.copy(state = RelayState.RELAY_DOWN, host = "relay.example", version = null)
        assertEquals(
            listOf(
                ServerInfoRow.Mumbot(emptyList()),
                ServerInfoRow.Relay(RelayState.RELAY_DOWN, "relay.example"),
                ServerInfoRow.MumpeerVersion(null),
            ),
            serverInfoSections("Nordlicht", serverInfo(relay)).server.drop(4),
        )
    }

    @Test
    fun anOlderServerShowsOnlyTheFiguresSinceConnecting() {
        assertEquals(
            listOf(
                ConnectionRow.Ping(42u),
                ConnectionRow.Loss(13u),
                ConnectionRow.Late(5u),
                ConnectionRow.Bandwidth(72u),
                ConnectionRow.Transport(VoiceTransport.UDP),
                ConnectionRow.Client("Mumble 1.5.735"),
                ConnectionRow.OperatingSystem("Android 16"),
            ),
            connectionRows(connection()),
        )
    }

    @Test
    fun aMumble16ServerAddsTheRecentWindowNextToTheFiguresSinceConnecting() {
        val recent = RecentPackets(windowSecs = 300u, lossPermille = 30u, latePermille = 2u)
        assertEquals(
            listOf(
                ConnectionRow.Ping(42u),
                ConnectionRow.Loss(13u),
                ConnectionRow.RecentLoss(300u, 30u),
                ConnectionRow.Late(5u),
                ConnectionRow.RecentLate(300u, 2u),
            ),
            connectionRows(connection(recent)).take(5),
        )
    }

    @Test
    fun figuresTheServerDidNotReturnAreLeftOut() {
        val bare = PersonConnection(
            session = 7u,
            pingMs = 80u,
            lossPermille = null,
            latePermille = null,
            recent = RecentPackets(windowSecs = 300u, lossPermille = null, latePermille = null),
            bandwidthKbps = null,
            transport = null,
            client = null,
            os = null,
        )
        assertEquals(listOf(ConnectionRow.Ping(80u)), connectionRows(bare))
    }

    private fun serverInfo(relay: ServerRelay) = mockupServerInfo(relay)

    private fun connection(recent: RecentPackets? = null) = mockupConnection(7u, recent)
}
