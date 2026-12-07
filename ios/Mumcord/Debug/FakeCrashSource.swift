// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation
import MumcordBridge

/// A saved report as the bridge lists it; 14 Nov 2023 for the default time.
func crashReport(
    _ id: String,
    createdMs: Int64 = 1_700_000_000_000,
    kind: CrashKind = .panic,
    cause: String = "attempt to subtract with overflow",
    version: String = "0.8.0",
    uploaded: Bool = false
) -> CrashReport {
    CrashReport(id: id, createdMs: createdMs, version: version, kind: kind, cause: cause, uploaded: uploaded)
}

/// The text the fake gives as the preview of a report, laid out as the engine writes one; the
/// comment comes last, as the engine adds it.
func crashPreview(_ report: CrashReport, comment: String) -> String {
    let kind = switch report.kind {
    case .panic: "panic"
    case .foreign: "foreign"
    case .signal(let name): "signal \(name)"
    case .unexpected: "unexpected"
    }
    var text = """
    Mumcord crash report
    version: \(report.version)
    time: \(report.createdMs / 1000)
    kind: \(kind)
    thread: tokio-runtime-worker
    cause: \(report.cause)
    uptime: 0h 42m 07s

    system:
    os: ios 26.5 aarch64
    cpu: 6 threads (aarch64)

    last log lines:
    INFO voice: connected, 48 kbit/s
    """
    if !comment.isEmpty { text += "\n\ncomment:\n\(comment)" }
    return text + "\n"
}

/// Crash reports without the engine: it records what would have been sent and sends nothing.
/// `unseen` is handed out once, as the bridge does.
final class FakeCrashSource: CrashSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _reports: [CrashReport]
    private var _unseen: [CrashReport]
    private var _uploads: [(id: String, comment: String)] = []
    private var _uploadWorks = true
    private var _listWorks = true
    private var _unseenTaken = false

    init(_ reports: [CrashReport], unseen: [CrashReport]? = nil) {
        _reports = reports
        _unseen = unseen ?? reports
    }

    private func locked<Value>(_ body: () throws -> Value) rethrows -> Value {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    var reports: [CrashReport] { locked { _reports } }
    /// What would have been sent, in order: the report's id and the comment.
    var uploads: [(id: String, comment: String)] { locked { _uploads } }
    /// The new reports were asked for.
    var unseenTaken: Bool { locked { _unseenTaken } }
    var uploadWorks: Bool {
        get { locked { _uploadWorks } }
        set { locked { _uploadWorks = newValue } }
    }
    var listWorks: Bool {
        get { locked { _listWorks } }
        set { locked { _listWorks = newValue } }
    }

    struct Unreadable: Error {}

    func list() throws -> [CrashReport] {
        try locked {
            guard _listWorks else { throw Unreadable() }
            return _reports.sorted { $0.createdMs > $1.createdMs }
        }
    }

    func takeUnseen() -> [CrashReport] {
        locked {
            _unseenTaken = true
            defer { _unseen = [] }
            return _unseen
        }
    }

    func preview(id: String, comment: String) throws -> String {
        guard let report = locked({ _reports.first { $0.id == id } }) else { throw Unreadable() }
        return crashPreview(report, comment: comment)
    }

    func delete(id: String) {
        locked { _reports.removeAll { $0.id == id } }
    }

    func deleteAll() {
        locked { _reports.removeAll() }
    }

    func upload(id: String, comment: String) async -> Bool {
        locked {
            guard _uploadWorks else { return false }
            _uploads.append((id, comment))
            _reports = _reports.map { report in
                var sent = report
                if sent.id == id { sent.uploaded = true }
                return sent
            }
            return true
        }
    }
}

/// The reports of the crash screenshots and UI tests: an app error, a native crash a week
/// earlier and the system ending the app, which is never shown.
enum CrashMockup {
    static let panic = crashReport(
        "crash-1777900000.txt",
        createdMs: 1_777_900_000_000,
        cause: "attempt to subtract with overflow at crates/engine/src/voice/jitter.rs:212"
    )
    static let native = crashReport(
        "crash-1777300000.txt",
        createdMs: 1_777_300_000_000,
        kind: .signal(name: "SIGSEGV"),
        cause: "Mumcord was stopped by SIGSEGV",
        uploaded: true
    )
    static let killed = crashReport("crash-1777950000.txt", createdMs: 1_777_950_000_000, kind: .unexpected)
}
#endif
