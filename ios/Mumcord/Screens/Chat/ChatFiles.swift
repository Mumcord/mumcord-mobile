// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

// File sharing in the channel chat (FR-5.110 … FR-5.114): the files chosen for the message field
// and what the cards of shared files ask the system to do. The rules are the engine's; this is
// what the screen remembers about them. The same rules as on Android (`ChatFiles.kt`).

/// At most this many files per message (FR-7.11).
let maxAttachedFiles = 10

/// The largest file that can be shared, 2 GiB (FR-7.12); the bridge says the same.
let maxSharedFileBytes: Int64 = 2 * 1024 * 1024 * 1024

/// A file the user chose in a system picker. `size` is nil when the system did not say.
struct PickedFile: Equatable, Sendable {
    /// Where the picker put the file for the app to read.
    let source: URL
    let name: String
    let size: Int64?
}

/// Copies a picked file to a path of the app; false when it could not be read.
typealias FileCopier = @Sendable (_ source: URL, _ target: String) async -> Bool

/// Copies with the file system; the picker's file is only lent for a short time. A file the
/// photo picker handed over already lies in the app's temporary folder and is moved instead.
let systemFileCopier: FileCopier = { source, target in
    await Task.detached {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let destination = URL(fileURLWithPath: target)
        do {
            if source.path.hasPrefix(manager.temporaryDirectory.path) {
                try manager.moveItem(at: source, to: destination)
            } else {
                try manager.copyItem(at: source, to: destination)
            }
            return true
        } catch {
            // No file name in the log: it may be personal.
            AppLog.write("copying a chosen file failed: \(type(of: error))")
            return false
        }
    }.value
}

/// Where a chosen file is on its way into the message field.
enum AttachPhase: Equatable {
    /// The app copies it from the picker; shown as "Checking…".
    case copying
    /// The engine has it as a chip.
    case chip(FileChip)
    /// Over 2 GB: refused at once, nothing was copied.
    case tooLarge
    /// It could not be read from the phone.
    case unreadable
}

/// A file in the message field. `key` is the app's own, the chip id comes later.
struct AttachedFile: Equatable, Identifiable {
    let key: Int64
    let name: String
    var size: Int64?
    var phase: AttachPhase

    var id: Int64 { key }

    var chipId: UInt64? {
        if case .chip(let chip) = phase { return chip.id }
        return nil
    }

    var ready: Bool {
        if case .chip(let chip) = phase { return chip.state == .ready }
        return false
    }
}

/// What a file card asks the system to do with a downloaded file.
enum FileRequestKind: Equatable {
    case open
    case save
}

/// `path` is inside the app's own storage; `name` was sanitised by the engine.
struct FileRequest: Equatable, Identifiable {
    let kind: FileRequestKind
    let path: String
    let name: String

    var id: String { "\(kind)-\(path)" }
}

extension ChatLocal {
    /// A file card changed: every message that carries it shows the new state.
    func fileCardChanged(_ card: FileCard) -> ChatLocal {
        guard messages.contains(where: { $0.file?.shareId == card.shareId }) else { return self }
        var next = self
        next.messages = messages.map { message in
            guard message.file?.shareId == card.shareId else { return message }
            var changed = message
            changed.file = card
            return changed
        }
        return next
    }

    /// A chip of the engine changed; a sent one leaves the message field.
    func fileChipChanged(_ chip: FileChip) -> ChatLocal {
        guard attached.contains(where: { $0.chipId == chip.id }) else { return self }
        var next = self
        if chip.state == .sent {
            next.attached.removeAll { $0.chipId == chip.id }
            return next
        }
        next.attached = attached.map { file in
            guard file.chipId == chip.id else { return file }
            var changed = file
            changed.size = chip.size.map { Int64($0) } ?? file.size
            changed.phase = .chip(chip)
            return changed
        }
        return next
    }

    /// The files the user picked join the message field: up to `maxAttachedFiles` in all, the
    /// rest is refused. One over 2 GB is refused at once. Returns the new state, the files to
    /// copy and whether some were refused for being too many.
    func filesPicked(_ files: [PickedFile], firstKey: Int64) -> (ChatLocal, [(Int64, PickedFile)], Bool) {
        let room = max(0, maxAttachedFiles - attached.count)
        let taken = Array(files.prefix(room))
        var next = self
        var toCopy: [(Int64, PickedFile)] = []
        for (index, file) in taken.enumerated() {
            let key = firstKey + Int64(index)
            let tooLarge = (file.size ?? 0) > maxSharedFileBytes
            next.attached.append(AttachedFile(key: key, name: file.name, size: file.size, phase: tooLarge ? .tooLarge : .copying))
            if !tooLarge { toCopy.append((key, file)) }
        }
        return (next, toCopy, files.count > room)
    }

    /// The copy of `key` is done (or failed): it becomes the engine's chip.
    func fileAttached(_ key: Int64, chip: FileChip?) -> ChatLocal {
        var next = self
        next.attached = attached.map { file in
            guard file.key == key else { return file }
            var changed = file
            if let chip {
                changed.size = chip.size.map { Int64($0) } ?? file.size
                changed.phase = .chip(chip)
            } else {
                changed.phase = .unreadable
            }
            return changed
        }
        return next
    }

    /// Ready files go with the next send: none is still being copied.
    var filesReady: Bool {
        edit == nil && attached.contains(where: \.ready) && !attached.contains { $0.phase == .copying }
    }
}

extension FileCard {
    /// Whether the card offers "Download" (or "Retry") right now.
    var canDownload: Bool {
        guard !own, downloadBlock == nil else { return false }
        switch state {
        case .available, .failed, .cancelled: return true
        default: return false
        }
    }

    /// Whether a download waits or runs, so "Cancel" is offered.
    var downloading: Bool {
        switch state {
        case .requested, .queued, .downloading: return true
        default: return false
        }
    }
}

extension [ChatMessage] {
    /// The card with `shareId`.
    func card(_ shareId: String) -> FileCard? {
        lazy.compactMap(\.file).first { $0.shareId == shareId }
    }
}

/// The type a card shows next to the size: the extension in capitals, as on the desktop.
func fileTypeLabel(_ name: String) -> String {
    guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
    let ext = name[name.index(after: dot)...]
    return ext.isEmpty || ext.count > 8 ? "" : ext.uppercased()
}

/// The short checksum of a card, "3f9a…c21e".
func shortChecksum(_ sha256: String) -> String {
    sha256.count <= 8 ? sha256 : "\(sha256.prefix(4))…\(sha256.suffix(4))"
}
