// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation

/// The answer of GitHub's latest-release API for `version`, as the update check reads it; the
/// fields it does not look at are left out.
func releaseJSON(
    _ version: String,
    draft: Bool = false,
    prerelease: Bool = false,
    page: String? = nil
) -> Data {
    let fields: [String: Any] = [
        "tag_name": "v\(version)",
        "draft": draft,
        "prerelease": prerelease,
        "html_url": page ?? "\(repositoryURL)/releases/tag/v\(version)",
        "name": "Mumcord Mobile \(version)",
    ]
    return try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
}

/// Stands in for GitHub in debug launches and tests: it answers with a canned release, or fails,
/// and counts how often it was asked. Nothing leaves the phone.
final class FakeReleaseSource: ReleaseSource, @unchecked Sendable {
    private let lock = NSLock()
    private var answer: Result<Data, Error>
    private var _asked = 0

    init(_ answer: Result<Data, Error>) {
        self.answer = answer
    }

    var asked: Int { lock.withLock { _asked } }

    func answer(with answer: Result<Data, Error>) {
        lock.withLock { self.answer = answer }
    }

    func latestReleaseJSON() async throws -> Data {
        try lock.withLock {
            _asked += 1
            return try answer.get()
        }
    }
}
#endif
