// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import XCTest
@testable import Mumcord

/// Crashes in the app's own code (FR-5.103), as `ForeignCrashHandlerTest` on Android: what the
/// SIGTRAP handler writes, how the next start turns it into a report, and what an uncaught
/// Objective-C exception hands the engine. Nothing here ends the test process or writes into the
/// app's crash folder: the engine's `crashRecordForeign` is replaced by a recorder.
final class CrashReportingTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// What `mumcord_trap_write` writes for these arguments.
    private func trapRecord(pc: UInt, fp: UInt, low: UInt, high: UInt) throws -> String {
        let url = folder.appendingPathComponent("record")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        mumcord_trap_write(handle.fileDescriptor, pc, fp, low, high)
        try handle.close()
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// An address inside the app's own code, the image it lies in (`Mumcord`, or
    /// `Mumcord.debug.dylib` in a debug build) and where that image starts.
    private var appCode: (address: UInt, image: String, imageStart: UInt) {
        let address = unsafeBitCast(mumcord_abort_default as @convention(c) () -> Void, to: UInt.self)
        var info = Dl_info()
        XCTAssertNotEqual(dladdr(UnsafeRawPointer(bitPattern: address), &info), 0)
        let path = info.dli_fname.map { String(cString: $0) } ?? ""
        return (address, URL(fileURLWithPath: path).lastPathComponent, UInt(bitPattern: info.dli_fbase))
    }

    func testTheHandlerNamesTheImageAndTheOffsetOfEachFrameAndFollowsTheFramePointers() throws {
        let code = appCode
        let offset = code.address - code.imageStart
        // Three frame records on a made-up stack: each holds the caller's record and a return
        // address; the last has no caller.
        let words = 6
        let stack = UnsafeMutableRawPointer.allocate(byteCount: words * MemoryLayout<UInt>.size, alignment: 16)
        defer { stack.deallocate() }
        let slots = stack.bindMemory(to: UInt.self, capacity: words)
        let base = UInt(bitPattern: stack)
        let word = UInt(MemoryLayout<UInt>.size)
        slots[0] = base + 2 * word
        slots[1] = code.address + 4
        slots[2] = base + 4 * word
        slots[3] = 0x10
        slots[4] = 0
        slots[5] = code.address + 8

        let record = try trapRecord(pc: code.address, fp: base, low: base, high: base + UInt(words) * word)

        let hex = { (value: UInt) in "0x" + String(value, radix: 16) }
        XCTAssertEqual(record, """
        SIGTRAP
        frame \(code.image) \(hex(offset))
        frame \(code.image) \(hex(offset + 4))
        frame ? 0x10
        frame \(code.image) \(hex(offset + 8))

        """)
    }

    func testAFramePointerOutsideTheStackEndsTheWalkWithoutReadingIt() throws {
        let code = appCode
        let record = try trapRecord(pc: code.address, fp: 0x1000, low: 0x2000, high: 0x3000)
        XCTAssertEqual(record, "SIGTRAP\nframe \(code.image) 0x\(String(code.address - code.imageStart, radix: 16))\n")
    }

    func testATrapRecordBecomesTheFramesOfAppleCallStackSymbolsWithoutPaths() throws {
        let report = try XCTUnwrap(CrashReporting.trapReport("SIGTRAP\nframe Mumcord 0x12abc\nframe ? 0x10\nframe libswiftCore.dylib 0x400\n"))
        XCTAssertEqual(report.cause, "Swift runtime failure (SIGTRAP)")
        XCTAssertEqual(report.stack, """
        0   Mumcord   0x0000000000012abc Mumcord + 76476
        1   ???   0x0000000000000010
        2   libswiftCore.dylib   0x0000000000000400 libswiftCore.dylib + 1024
        """)
        XCTAssertNil(CrashReporting.trapReport("something else"))
    }

    func testTheNextStartSavesTheTrapOnceAndRemovesItsRecord() throws {
        let url = folder.appendingPathComponent(CrashReporting.trapRecordName)
        try "SIGTRAP\nframe Mumcord 0x10\n".write(to: url, atomically: true, encoding: .utf8)
        var recorded: [(String, String)] = []

        CrashReporting.recordTrap(at: url, record: { recorded.append(($0, $1)) }, log: { XCTFail($0) })

        XCTAssertEqual(recorded.map(\.0), ["Swift runtime failure (SIGTRAP)"])
        XCTAssertEqual(recorded.map(\.1), ["0   Mumcord   0x0000000000000010 Mumcord + 16"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testARecordThatCannotBeSavedIsStillRemovedAndTheFailureLogged() throws {
        struct NoFolder: Error {}
        let url = folder.appendingPathComponent(CrashReporting.trapRecordName)
        try "SIGTRAP\n".write(to: url, atomically: true, encoding: .utf8)
        var logged: [String] = []

        CrashReporting.recordTrap(at: url, record: { _, _ in throw NoFolder() }, log: { logged.append($0) })

        XCTAssertEqual(logged, ["saving the Swift crash report failed: NoFolder"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAnUncaughtExceptionIsSavedThenSIGABRTIsGivenBackAndTheNextHandlerRuns() {
        var recorded: [(String, String)] = []
        var steps: [String] = []
        let handler = UncaughtExceptions(
            record: { recorded.append(($0, $1)); steps.append("record") },
            afterRecord: { steps.append("SIGABRT to the system") },
            log: { XCTFail($0) },
            next: nil
        )
        let exception = NSException(name: .invalidArgumentException, reason: "no server at 10.0.0.7", userInfo: nil)

        handler.handle(exception)

        // The engine drops the message after the type (`crash::record_foreign`).
        XCTAssertEqual(recorded.map(\.0), ["NSInvalidArgumentException: no server at 10.0.0.7"])
        XCTAssertEqual(steps, ["record", "SIGABRT to the system"])
    }

    func testWhenSavingFailsTheEngineStillGetsSIGABRT() {
        struct NoFolder: Error {}
        var steps: [String] = []
        let handler = UncaughtExceptions(
            record: { _, _ in throw NoFolder() },
            afterRecord: { steps.append("SIGABRT to the system") },
            log: { steps.append($0) },
            next: nil
        )

        handler.handle(NSException(name: .genericException, reason: nil, userInfo: nil))

        XCTAssertEqual(steps, ["saving the crash report failed: NoFolder"])
    }

    func testAnExceptionReportStartsWithItsTypeAndListsTheFrames() {
        let frames = [
            "0   CoreFoundation   0x0000000180412345 __exceptionPreprocess + 160",
            "1   Mumcord   0x0000000100abc123 $s7Mumcord3fooyyF + 64",
        ]
        let report = CrashReporting.exceptionReport(name: "NSRangeException", reason: "index 3 beyond bounds", symbols: frames)
        XCTAssertEqual(report.cause, "NSRangeException: index 3 beyond bounds")
        XCTAssertEqual(report.stack, (["NSRangeException: index 3 beyond bounds"] + frames).joined(separator: "\n"))
        XCTAssertEqual(CrashReporting.exceptionReport(name: "Custom", reason: nil, symbols: []).cause, "Custom")
    }
}
