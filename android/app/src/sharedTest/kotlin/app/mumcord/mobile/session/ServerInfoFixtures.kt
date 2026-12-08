// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.PersonConnection
import app.mumcord.mobile.bridge.RecentPackets
import app.mumcord.mobile.bridge.RelayAllowedUse
import app.mumcord.mobile.bridge.RelayState
import app.mumcord.mobile.bridge.ServerCertificate
import app.mumcord.mobile.bridge.ServerInfo
import app.mumcord.mobile.bridge.ServerRelay
import app.mumcord.mobile.bridge.VoiceTransport

/** The relay rows of a server without a relay. */
val NO_RELAY = ServerRelay(
    bots = emptyList(),
    mumbotRunning = false,
    mumbotVersion = null,
    state = RelayState.NONE,
    host = null,
    version = null,
    uses = emptyList(),
)

/** A relay that is available, with a Mumbot and the version it reports. */
val AVAILABLE_RELAY = ServerRelay(
    bots = listOf("relaybot"),
    mumbotRunning = true,
    mumbotVersion = "0.6.0",
    state = RelayState.AVAILABLE,
    host = "relay.nordlicht.example",
    version = "0.9.2",
    uses = listOf(RelayAllowedUse.IMAGES, RelayAllowedUse.FILES, RelayAllowedUse.SCREEN_SHARING),
)

/** The server info of the mockup server, with [relay]. */
fun mockupServerInfo(relay: ServerRelay = NO_RELAY) = ServerInfo(
    address = "voice.nordlicht.example:64738",
    version = "1.5.735",
    os = "Linux",
    certificate = ServerCertificate(
        trusted = true,
        issuer = "R11",
        validFrom = "2026-10-01",
        validUntil = "2026-12-30",
        fingerprint = "3F:9A:1C:77:0B:E2:54:D8:6A:91:C3:2F:48:B0:7E:15:A6:D9:0C:3B:82:F4:5E:61:C7:19:AD:30:6B:E8:92:4F",
    ),
    relay = relay,
)

/** A person's figures as an older server sends them, or with [recent] as a Mumble 1.6 server does. */
fun mockupConnection(session: UInt, recent: RecentPackets? = null) = PersonConnection(
    session = session,
    pingMs = 42u,
    lossPermille = 13u,
    latePermille = 5u,
    recent = recent,
    bandwidthKbps = 72u,
    transport = VoiceTransport.UDP,
    client = "Mumble 1.5.735",
    os = "Android 16",
)
