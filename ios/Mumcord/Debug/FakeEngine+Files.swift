// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation
import MumcordBridge

/// File sharing of the fake engine (FR-5.110 … FR-5.114), behind a lock of its own. The copies
/// of chosen files are real files in the temporary folder, so the app's copier can be tested.
final class FakeFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var _unavailable: FileSharingUnavailable?
    private var _chips: [UInt64: String] = [:]
    private var _removedChips: [UInt64] = []
    private var _downloads: [String] = []
    private var _cancelled: [String] = []
    private var _stopped: [String] = []
    private var _downloaded: [String: String] = [:]
    private var nextChip: UInt64 = 1
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fake-shares", isDirectory: true)

    private func locked<Value>(_ body: () throws -> Value) rethrows -> Value {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// Why files cannot be shared; nil when they can.
    var unavailable: FileSharingUnavailable? {
        get { locked { _unavailable } }
        set { locked { _unavailable = newValue } }
    }

    var removedChips: [UInt64] { locked { _removedChips } }
    var downloads: [String] { locked { _downloads } }
    var cancelled: [String] { locked { _cancelled } }
    var stopped: [String] { locked { _stopped } }

    /// Where a test put a downloaded file; none means it is gone.
    var downloaded: [String: String] {
        get { locked { _downloaded } }
        set { locked { _downloaded = newValue } }
    }

    fileprivate func target(_ name: String) throws -> String {
        let id = locked { nextChip }
        let folder = folder.appendingPathComponent("\(id)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name).path
    }

    fileprivate func add(_ path: String) -> FileChip {
        locked {
            let id = nextChip
            nextChip += 1
            _chips[id] = path
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value
            return FileChip(id: id, name: URL(fileURLWithPath: path).lastPathComponent, size: size ?? 0, state: .ready)
        }
    }

    fileprivate func remove(_ id: UInt64) {
        locked {
            _chips[id] = nil
            _removedChips.append(id)
        }
    }

    /// The chips that are sent, with the name of their file; they leave the field.
    func take(_ ids: [UInt64]) -> [(UInt64, String)] {
        locked {
            ids.compactMap { id in _chips.removeValue(forKey: id).map { (id, URL(fileURLWithPath: $0).lastPathComponent) } }
        }
    }

    fileprivate func record(download shareId: String) { locked { _downloads.append(shareId) } }
    fileprivate func record(cancel shareId: String) { locked { _cancelled.append(shareId) } }
    fileprivate func record(stop shareId: String) { locked { _stopped.append(shareId) } }
}

extension FakeEngine {
    func fileSharingUnavailable() throws -> FileSharingUnavailable? {
        files.unavailable
    }

    func fileCopyTarget(name: String) throws -> String {
        try files.target(name)
    }

    func fileChipAdd(path: String) throws -> FileChip {
        guard FileManager.default.fileExists(atPath: path) else { throw BridgeError.InvalidInput(detail: "not a copy") }
        return files.add(path)
    }

    func fileChipRemove(chipId: UInt64) {
        files.remove(chipId)
    }

    func fileStopSharing(shareId: String) {
        files.record(stop: shareId)
    }

    func downloadFile(shareId: String) async throws {
        files.record(download: shareId)
    }

    func cancelFileDownload(shareId: String) throws {
        files.record(cancel: shareId)
    }

    func downloadedFilePath(shareId: String) throws -> String {
        guard let path = files.downloaded[shareId] else { throw BridgeError.NotFound(detail: "the file is no longer on this phone") }
        return path
    }
}

/// A shared file as a card shows it; by default one of somebody else that can be downloaded.
func fileCard(
    shareId: String = "0123456789abcdef0123456789abcdef",
    name: String = "holiday-clip.mp4",
    size: UInt64 = 48_200_000,
    senderName: String = "Alice",
    own: Bool = false,
    risky: Bool = false,
    state: FileCardState = .available,
    downloadBlock: FileDownloadBlock? = nil,
    share: OwnShare? = nil,
    expiresAtMs: Int64 = 0
) -> FileCard {
    FileCard(
        shareId: shareId,
        name: name,
        size: size,
        mime: "video/mp4",
        sha256: "3f9a2b7c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5dc21e",
        expiresAtMs: expiresAtMs,
        senderName: senderName,
        own: own,
        risky: risky,
        state: state,
        downloadBlock: downloadBlock ?? (own ? .own : nil),
        share: share
    )
}
#endif
