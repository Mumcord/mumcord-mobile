// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

/// Crash reports (FR-5.103) start before anything creates the engine, so that a crash while it
/// starts is caught too. The engine records Rust panics and fatal signals; the app adds what
/// happens in its own code, as Android's `ForeignCrashHandler` does for Kotlin: an uncaught
/// Objective-C exception is saved at once through `crashRecordForeign`, a Swift runtime failure
/// (SIGTRAP, see `CrashTrap.h`) is noted by a signal handler and saved at the next start. The
/// engine keeps only the exception types and the stack frames of both. Reports stay on the phone
/// until the user sends one; without them the app works on, only crashes are not saved.
enum CrashReporting {
    /// Called once, at the start of the process.
    static func install(log: @escaping @Sendable (String) -> Void) {
        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dir = support.appendingPathComponent("crash-reports", isDirectory: true)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            // The app's folders hold a random id of this install; reports show them as `<private>`.
            let roots = [NSHomeDirectory(), Bundle.main.bundleURL.deletingLastPathComponent().path]
            try crashInstall(dir: dir.path, appVersion: version, privateRoots: roots)
            let trapRecord = dir.appendingPathComponent(trapRecordName)
            if FileManager.default.fileExists(atPath: trapRecord.path) {
                // The engine gathers the phone's details for its reports on a thread of its own
                // as it starts; the report of the last run waits a moment for them. Only after a
                // crash.
                Thread.sleep(forTimeInterval: 0.1)
                recordTrap(at: trapRecord, record: crashRecordForeign, log: log)
            }
            UncaughtExceptions.install(UncaughtExceptions(
                record: crashRecordForeign,
                afterRecord: mumcord_abort_default,
                log: log,
                next: NSGetUncaughtExceptionHandler()
            ))
            if mumcord_trap_install(trapRecord.path) != 0 {
                log("Swift runtime failures are not saved as crash reports")
            }
        } catch {
            log("crash reports unavailable: \(type(of: error))")
        }
    }

    /// The file the SIGTRAP handler writes, inside the crash folder.
    static let trapRecordName = "swift-trap"

    /// Turns the record a Swift runtime failure left (see `CrashTrap.h`) into a report and removes
    /// it, also when it cannot be read or saved, so it is never reported twice.
    static func recordTrap(
        at url: URL,
        record: (_ cause: String, _ stack: String) throws -> Void,
        log: (String) -> Void
    ) {
        let text = try? String(contentsOf: url, encoding: .utf8)
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            log("removing the Swift crash record failed: \(type(of: error))")
        }
        guard let text, let report = trapReport(text) else {
            log("the Swift crash record was unreadable")
            return
        }
        do {
            try record(report.cause, report.stack)
        } catch {
            log("saving the Swift crash report failed: \(type(of: error))")
        }
    }

    /// The cause and stack of a trap record, the stack in the form of Apple's call stack symbols,
    /// which the engine keeps as frames: `0   Mumcord   0x0000000000012abc Mumcord + 76476`. The
    /// address counts from the start of the image. Nil when the text is no trap record.
    static func trapReport(_ record: String) -> (cause: String, stack: String)? {
        var lines = record.split(separator: "\n", omittingEmptySubsequences: true).makeIterator()
        guard lines.next() == "SIGTRAP" else { return nil }
        var frames: [String] = []
        while let line = lines.next() {
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "frame", parts[2].hasPrefix("0x"),
                  let value = UInt64(parts[2].dropFirst(2), radix: 16) else { continue }
            let image = String(parts[1])
            let hex = "0x" + String(String(value, radix: 16).leftPadded(to: 16))
            let index = String(frames.count).padding(toLength: 4, withPad: " ", startingAt: 0)
            frames.append(image == "?" ? "\(index)???   \(hex)" : "\(index)\(image)   \(hex) \(image) + \(value)")
        }
        return ("Swift runtime failure (SIGTRAP)", frames.joined(separator: "\n"))
    }

    /// The cause and stack the engine gets for an Objective-C exception, as for a Kotlin one: the
    /// first line `Type: message` (the engine keeps the type) and the frames.
    static func exceptionReport(name: String, reason: String?, symbols: [String]) -> (cause: String, stack: String) {
        let cause = reason.map { "\(name): \($0)" } ?? name
        return (cause, ([cause] + symbols).joined(separator: "\n"))
    }
}

/// Saves an uncaught Objective-C exception as a crash report through the engine, then hands it
/// on to the handler that was there before; the runtime ends the app with `abort()` afterwards,
/// as it always does.
struct UncaughtExceptions {
    let record: (_ cause: String, _ stack: String) throws -> Void
    /// Runs once the report is saved (SIGABRT back to the system, see `mumcord_abort_default`).
    let afterRecord: () -> Void
    let log: (String) -> Void
    let next: (@convention(c) (NSException) -> Void)?

    func handle(_ exception: NSException) {
        let report = CrashReporting.exceptionReport(
            name: exception.name.rawValue,
            reason: exception.reason,
            symbols: exception.callStackSymbols
        )
        do {
            try record(report.cause, report.stack)
            afterRecord()
        } catch {
            // The app is ending either way; the exception must still reach the next handler.
            log("saving the crash report failed: \(type(of: error))")
        }
        next?(exception)
    }

    /// The one handler of the process; the system's C callback cannot carry it.
    nonisolated(unsafe) private static var installed: UncaughtExceptions?

    static func install(_ handler: UncaughtExceptions) {
        installed = handler
        NSSetUncaughtExceptionHandler { exception in
            UncaughtExceptions.installed?.handle(exception)
        }
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}
