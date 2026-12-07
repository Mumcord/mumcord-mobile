// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The latest published release of the app, as the JSON text GitHub answers with.
protocol ReleaseSource: Sendable {
    func latestReleaseJSON() async throws -> Data
}

/// The API address of the latest release: GitHub leaves out drafts and pre-releases there.
let latestReleaseURL = URL(string: "https://api.github.com/repos/Mumcord/mumcord-mobile/releases/latest")!

/// The answer of GitHub could not be used as it came.
enum ReleaseFetchError: Error {
    case status(Int)
    case tooLarge
}

/// Asks GitHub for the latest release (FR-5.102). Nothing but the request itself is sent: no
/// identifier of the phone or the user, no cookies and no cache. Redirects are not followed and
/// the answer is cut off at `maxAnswerBytes`, because it is untrusted.
final class GitHubReleaseSource: NSObject, ReleaseSource, URLSessionTaskDelegate {
    /// A release answer is a few kilobytes; long release notes stay far below this.
    static let maxAnswerBytes = 256 * 1024
    static let timeout: TimeInterval = 15

    private let url: URL

    init(url: URL = latestReleaseURL) {
        self.url = url
    }

    func latestReleaseJSON() async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Mumcord-Mobile", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ReleaseFetchError.status(status) }
        if response.expectedContentLength > Self.maxAnswerBytes { throw ReleaseFetchError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < Self.maxAnswerBytes else { throw ReleaseFetchError.tooLarge }
            data.append(byte)
        }
        return data
    }

    /// A redirect is not followed: the answer then is the redirect itself, which is no 200.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
