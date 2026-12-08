// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge

/// A row of the server info (FR-5.134): the rows of the desktop's server info panel that make
/// sense on a phone (decision D-19). Values are untrusted text from the server; nil shows "—".
enum ServerInfoRow: Equatable {
    case name(String)
    case address(String?)
    case version(String?)
    case operatingSystem(String?)
    /// "Mumbot": the bots announcing a relay, "No" when none does.
    case mumbot(bots: [String])
    /// Only while a Mumbot is connected.
    case mumbotVersion(String?)
    /// "Mumpeer relay": the relay's state, with its host while it is available.
    case relay(state: RelayState, host: String?)
    /// "Mumpeer version": only on a server with a relay.
    case mumpeerVersion(String?)
    /// "Relay allows": only while the relay is available and allows something.
    case relayAllows([RelayAllowedUse])
    case certificateStatus(trusted: Bool)
    case certificateIssuer(String?)
    /// "Valid": from and until, or the one that is known.
    case certificateValid(from: String?, until: String?)
    case certificateFingerprint(String?)
}

/// The two sections of the server info, in the desktop's order.
struct ServerInfoSections: Equatable {
    let server: [ServerInfoRow]
    let certificate: [ServerInfoRow]
}

/// The rows of `info` for the saved server called `serverName`.
func serverInfoSections(serverName: String, info: ServerInfo) -> ServerInfoSections {
    let relay = info.relay
    var server: [ServerInfoRow] = [
        .name(serverName),
        .address(info.address),
        .version(info.version),
        .operatingSystem(info.os),
        .mumbot(bots: relay.bots),
    ]
    if relay.mumbotRunning { server.append(.mumbotVersion(relay.mumbotVersion)) }
    server.append(.relay(state: relay.state, host: relay.host))
    if relay.host != nil { server.append(.mumpeerVersion(relay.version)) }
    if relay.state == .available && !relay.uses.isEmpty { server.append(.relayAllows(relay.uses)) }
    let certificate = info.certificate
    return ServerInfoSections(
        server: server,
        certificate: [
            .certificateStatus(trusted: certificate.trusted),
            .certificateIssuer(certificate.issuer),
            .certificateValid(from: certificate.validFrom, until: certificate.validUntil),
            .certificateFingerprint(certificate.fingerprint),
        ]
    )
}

/// A row of a person's connection info (FR-5.134), as on the desktop: only the figures the
/// server returned, and the recent-window figures of a Mumble 1.6 server next to those since
/// connecting. Shares are in per mille, as the bridge gives them.
enum ConnectionRow: Equatable {
    case ping(ms: UInt32)
    case loss(permille: UInt16)
    case recentLoss(windowSecs: UInt32, permille: UInt16)
    case late(permille: UInt16)
    case recentLate(windowSecs: UInt32, permille: UInt16)
    case bandwidth(kbps: UInt32)
    case transport(VoiceTransport)
    /// Untrusted text from the other client.
    case client(String)
    /// Untrusted text from the other client.
    case operatingSystem(String)
}

func connectionRows(_ connection: PersonConnection) -> [ConnectionRow] {
    var rows: [ConnectionRow] = []
    let recent = connection.recent
    if let ms = connection.pingMs { rows.append(.ping(ms: ms)) }
    if let loss = connection.lossPermille { rows.append(.loss(permille: loss)) }
    if let recent, let loss = recent.lossPermille { rows.append(.recentLoss(windowSecs: recent.windowSecs, permille: loss)) }
    if let late = connection.latePermille { rows.append(.late(permille: late)) }
    if let recent, let late = recent.latePermille { rows.append(.recentLate(windowSecs: recent.windowSecs, permille: late)) }
    if let kbps = connection.bandwidthKbps { rows.append(.bandwidth(kbps: kbps)) }
    if let transport = connection.transport { rows.append(.transport(transport)) }
    if let client = connection.client { rows.append(.client(client)) }
    if let os = connection.os { rows.append(.operatingSystem(os)) }
    return rows
}
