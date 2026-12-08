// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation
import MumcordBridge

/// The relay rows of a server without a relay.
let noRelay = ServerRelay(
    bots: [],
    mumbotRunning: false,
    mumbotVersion: nil,
    state: .none,
    host: nil,
    version: nil,
    uses: []
)

/// A relay that is available, with a Mumbot and the version it reports.
let availableRelay = ServerRelay(
    bots: ["relaybot"],
    mumbotRunning: true,
    mumbotVersion: "0.6.0",
    state: .available,
    host: "relay.nordlicht.example",
    version: "0.9.2",
    uses: [.images, .files, .screenSharing]
)

/// The server info of the mockup server, with `relay`.
func mockupServerInfo(relay: ServerRelay = availableRelay) -> ServerInfo {
    ServerInfo(
        address: "voice.nordlicht.example:64738",
        version: "1.5.735",
        os: "Linux",
        certificate: ServerCertificate(
            trusted: true,
            issuer: "R11",
            validFrom: "2026-10-01",
            validUntil: "2026-12-30",
            fingerprint: "3F:9A:1C:77:0B:E2:54:D8:6A:91:C3:2F:48:B0:7E:15:A6:D9:0C:3B:82:F4:5E:61:C7:19:AD:30:6B:E8:92:4F"
        ),
        relay: relay
    )
}

/// A person's figures as an older server sends them, or with `recent` as a Mumble 1.6 server does.
func mockupConnection(session: UInt32, recent: RecentPackets? = nil) -> PersonConnection {
    PersonConnection(
        session: session,
        pingMs: 42,
        lossPermille: 13,
        latePermille: 5,
        recent: recent,
        bandwidthKbps: 72,
        transport: .udp,
        client: "Mumble 1.5.735",
        os: "Android 16"
    )
}

/// The server info and the connection figures of the fake engine, behind a lock of their own.
/// Watching a person answers at once with `connection`, as a Mumble 1.6 server would.
final class FakeServerInfo: @unchecked Sendable {
    private let lock = NSLock()
    private var _answer: ServerInfo? = mockupServerInfo()
    private var _failure: BridgeError?
    private var _reads = 0
    private var _watches: [UInt32?] = []
    private var _recent: RecentPackets? = RecentPackets(windowSecs: 300, lossPermille: 31, latePermille: 4)

    private func locked<Value>(_ body: () throws -> Value) rethrows -> Value {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// What `serverInfo` answers.
    var answer: ServerInfo? {
        get { locked { _answer } }
        set { locked { _answer = newValue } }
    }

    /// Thrown by reading the server info instead of answering.
    var failure: BridgeError? {
        get { locked { _failure } }
        set { locked { _failure = newValue } }
    }

    /// The recent window a watched person's figures come with; nil as from an older server.
    var recent: RecentPackets? {
        get { locked { _recent } }
        set { locked { _recent = newValue } }
    }

    /// How often the server info was read.
    var reads: Int { locked { _reads } }

    /// Every `watchPersonConnection` call, in order.
    var watches: [UInt32?] { locked { _watches } }

    fileprivate func read() throws -> ServerInfo? {
        try locked {
            _reads += 1
            if let failure = _failure { throw failure }
            return _answer
        }
    }

    /// Records the watch and gives the recent window the answer comes with.
    fileprivate func watch(_ session: UInt32?) -> RecentPackets? {
        locked {
            _watches.append(session)
            return _recent
        }
    }
}

extension FakeEngine {
    func serverInfo() async throws -> ServerInfo? {
        try serverInfoPart.read()
    }

    func watchPersonConnection(session: UInt32?) async throws {
        let recent = serverInfoPart.watch(session)
        if let session {
            emit(.personConnectionChanged(info: mockupConnection(session: session, recent: recent)))
        }
    }
}
#endif
