// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import app.mumcord.mobile.bridge.PersonConnection
import app.mumcord.mobile.bridge.RelayAllowedUse
import app.mumcord.mobile.bridge.RelayState
import app.mumcord.mobile.bridge.ServerInfo
import app.mumcord.mobile.bridge.VoiceTransport

/**
 * A row of the server info (FR-5.134): the rows of the desktop's server info panel that make
 * sense on a phone (decision D-19). Values are untrusted text from the server; null shows "—".
 */
sealed interface ServerInfoRow {
    data class Name(val name: String) : ServerInfoRow

    data class Address(val address: String?) : ServerInfoRow

    data class Version(val version: String?) : ServerInfoRow

    data class OperatingSystem(val os: String?) : ServerInfoRow

    /** "Mumbot": the bots announcing a relay, "No" when none does. */
    data class Mumbot(val bots: List<String>) : ServerInfoRow

    /** Only while a Mumbot is connected. */
    data class MumbotVersion(val version: String?) : ServerInfoRow

    /** "Mumpeer relay": the relay's state, with its host while it is available. */
    data class Relay(val state: RelayState, val host: String?) : ServerInfoRow

    /** "Mumpeer version": only on a server with a relay. */
    data class MumpeerVersion(val version: String?) : ServerInfoRow

    /** "Relay allows": only while the relay is available and allows something. */
    data class RelayAllows(val uses: List<RelayAllowedUse>) : ServerInfoRow

    data class CertificateStatus(val trusted: Boolean) : ServerInfoRow

    data class CertificateIssuer(val issuer: String?) : ServerInfoRow

    /** "Valid": from and until, or the one that is known. */
    data class CertificateValid(val from: String?, val until: String?) : ServerInfoRow

    data class CertificateFingerprint(val fingerprint: String?) : ServerInfoRow
}

/** The two sections of the server info, in the desktop's order. */
data class ServerInfoSections(val server: List<ServerInfoRow>, val certificate: List<ServerInfoRow>)

/** The rows of [info] for the saved server called [serverName]. */
fun serverInfoSections(serverName: String, info: ServerInfo): ServerInfoSections {
    val relay = info.relay
    val server = buildList {
        add(ServerInfoRow.Name(serverName))
        add(ServerInfoRow.Address(info.address))
        add(ServerInfoRow.Version(info.version))
        add(ServerInfoRow.OperatingSystem(info.os))
        add(ServerInfoRow.Mumbot(relay.bots))
        if (relay.mumbotRunning) add(ServerInfoRow.MumbotVersion(relay.mumbotVersion))
        add(ServerInfoRow.Relay(relay.state, relay.host))
        if (relay.host != null) add(ServerInfoRow.MumpeerVersion(relay.version))
        if (relay.state == RelayState.AVAILABLE && relay.uses.isNotEmpty()) add(ServerInfoRow.RelayAllows(relay.uses))
    }
    val certificate = info.certificate.let {
        listOf(
            ServerInfoRow.CertificateStatus(it.trusted),
            ServerInfoRow.CertificateIssuer(it.issuer),
            ServerInfoRow.CertificateValid(it.validFrom, it.validUntil),
            ServerInfoRow.CertificateFingerprint(it.fingerprint),
        )
    }
    return ServerInfoSections(server, certificate)
}

/**
 * A row of a person's connection info (FR-5.134), as on the desktop: only the figures the
 * server returned, and the recent-window figures of a Mumble 1.6 server next to those since
 * connecting.
 */
sealed interface ConnectionRow {
    data class Ping(val ms: UInt) : ConnectionRow

    /** Shares are in per mille, as the bridge gives them. */
    data class Loss(val permille: UShort) : ConnectionRow

    data class RecentLoss(val windowSecs: UInt, val permille: UShort) : ConnectionRow

    data class Late(val permille: UShort) : ConnectionRow

    data class RecentLate(val windowSecs: UInt, val permille: UShort) : ConnectionRow

    data class Bandwidth(val kbps: UInt) : ConnectionRow

    data class Transport(val transport: VoiceTransport) : ConnectionRow

    /** Untrusted text from the other client. */
    data class Client(val client: String) : ConnectionRow

    /** Untrusted text from the other client. */
    data class OperatingSystem(val os: String) : ConnectionRow
}

fun connectionRows(connection: PersonConnection): List<ConnectionRow> = buildList {
    val recent = connection.recent
    connection.pingMs?.let { add(ConnectionRow.Ping(it)) }
    connection.lossPermille?.let { add(ConnectionRow.Loss(it)) }
    recent?.lossPermille?.let { add(ConnectionRow.RecentLoss(recent.windowSecs, it)) }
    connection.latePermille?.let { add(ConnectionRow.Late(it)) }
    recent?.latePermille?.let { add(ConnectionRow.RecentLate(recent.windowSecs, it)) }
    connection.bandwidthKbps?.let { add(ConnectionRow.Bandwidth(it)) }
    connection.transport?.let { add(ConnectionRow.Transport(it)) }
    connection.client?.let { add(ConnectionRow.Client(it)) }
    connection.os?.let { add(ConnectionRow.OperatingSystem(it)) }
}
