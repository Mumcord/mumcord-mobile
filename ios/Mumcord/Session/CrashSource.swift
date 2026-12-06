// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

/// The crash reports the engine saved on the phone (FR-5.103). The app reaches them only through
/// this, so the tests can pass a fake and no test ever sends a report. Every function except
/// `upload` reads or writes files and blocks; they throw when the reports cannot be reached.
protocol CrashSource: AnyObject, Sendable {
    /// All saved reports, newest first.
    func list() throws -> [CrashReport]
    /// The reports of crashes the user has not been told about; each is returned only once.
    func takeUnseen() throws -> [CrashReport]
    /// Exactly the text `upload` sends for this report and comment.
    func preview(id: String, comment: String) throws -> String
    func delete(id: String) throws
    func deleteAll() throws
    /// Sends one report to the Mumcord crash server; false when it could not be sent.
    func upload(id: String, comment: String) async -> Bool
}

/// No reports at all: screens and tests that do not show any.
final class NoCrashes: CrashSource {
    struct Missing: Error {}

    func list() -> [CrashReport] { [] }
    func takeUnseen() -> [CrashReport] { [] }
    func preview(id: String, comment: String) throws -> String { throw Missing() }
    func delete(id: String) {}
    func deleteAll() {}
    func upload(id: String, comment: String) async -> Bool { false }
}

/// The reports of the bridge, in the folder `CrashReporting.install` gave `crashInstall`. The
/// upload runs on the engine, which the store creates when it does not exist yet.
final class BridgeCrashSource: CrashSource {
    private let store: SessionStore

    init(store: SessionStore) {
        self.store = store
    }

    func list() throws -> [CrashReport] { try crashList() }

    func takeUnseen() throws -> [CrashReport] { try crashTakeUnseen() }

    func preview(id: String, comment: String) throws -> String {
        try crashUploadPreview(id: id, comment: comment)
    }

    func delete(id: String) throws { try crashDelete(id: id) }

    func deleteAll() throws { try crashDeleteAll() }

    func upload(id: String, comment: String) async -> Bool {
        if case .ok = await store.call("crash upload", { try await $0.crashUpload(id: id, comment: comment) }) {
            return true
        }
        return false
    }
}
