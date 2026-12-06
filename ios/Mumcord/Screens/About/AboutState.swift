// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The third-party notices of the build (`THIRD_PARTY_NOTICES.txt` in the app, see project.yml).
protocol NoticesSource: Sendable {
    /// Called off the main thread.
    func read() throws -> String
}

/// The notices bundled into the app.
struct BundledNotices: NoticesSource {
    static let file = "THIRD_PARTY_NOTICES"

    func read() throws -> String {
        guard let url = Bundle.main.url(forResource: Self.file, withExtension: "txt") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
}

/// The licences screen: read once when it is first opened.
enum Licences: Equatable {
    case notRead
    case loading
    case failed
    /// The notices in blocks between empty lines, so that the list draws only what is visible.
    case loaded([NoticeBlock])
}

/// One block of the notices; a heading is a title the file set between rule lines.
struct NoticeBlock: Equatable, Hashable {
    let text: String
    var heading = false
}

/// Splits the notices at empty lines into blocks. The rule lines of the plain-text file (80
/// dashes, which would wrap on a phone) are left out; a block that had them is a heading.
func noticeBlocks(_ text: String) -> [NoticeBlock] {
    let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
    var blocks: [[Substring]] = [[]]
    for line in unified.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.allSatisfy({ $0.isWhitespace }) {
            if !(blocks.last?.isEmpty ?? true) { blocks.append([]) }
        } else {
            blocks[blocks.count - 1].append(line)
        }
    }
    return blocks.compactMap { lines in
        let content = lines.filter { !isRule($0) }
        let joined = content.joined(separator: "\n")
        guard !joined.allSatisfy({ $0.isWhitespace }) else { return nil }
        return NoticeBlock(text: joined, heading: content.count < lines.count)
    }
}

/// A line of at least ten dashes or equals signs and nothing else.
private func isRule(_ line: Substring) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    return trimmed.count >= 10 && trimmed.allSatisfy { $0 == "-" || $0 == "=" }
}

/// The About screen (no mockup).
struct AboutUiState: Equatable {
    let appVersion: String
    let engineVersion: String
    let sourceURL: URL
    let update: AvailableUpdate?
    /// Where the notice's action goes; nil while the build has no TestFlight page.
    let testFlightURL: URL?
}
