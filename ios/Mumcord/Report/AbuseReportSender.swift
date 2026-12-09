// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// What became of a report that was sent (Spec 29 FR-29.5).
enum ReportOutcome: Equatable, Sendable {
    /// `201`: the service keeps it under this number.
    case sent(id: String)
    /// `429`: too many reports from this network; `retryAfter` in seconds when the service said.
    case rateLimited(retryAfter: Int?)
    /// `400`: the service refused the report as it is.
    case refused
    /// `413`: the report is larger than the service takes.
    case tooLarge
    /// No connection, a timeout or another answer: the report was not sent.
    case notSent
}

/// Sends a report to the Mumcord report service. A seam, so tests and the debug build can stand
/// in for the service; nothing else in the app sends reports.
protocol AbuseReportSender: Sendable {
    func send(_ body: Data) async -> ReportOutcome
}

/// The address reports go to, from the build configuration (FR-5.144): the Info.plist key that
/// `MUMCORD_REPORT_URL` in `project.yml` fills.
enum ReportAddress {
    static let infoKey = "MumcordReportURL"

    /// The address of the build; only an `https` address counts.
    static func ofBuild(_ bundle: Bundle = .main) -> URL? {
        https(bundle.object(forInfoDictionaryKey: infoKey))
    }

    static func https(_ value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces),
              let url = URL(string: text),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }
}

/// Posts the report as JSON. Nothing but the report is sent: no cookies, no cache, no identifier
/// of the phone or the user. Redirects are not followed, and the answer is read only up to a
/// few kilobytes, because it is untrusted. Nothing is retried or queued (FR-29.5).
final class HTTPAbuseReportSender: NSObject, AbuseReportSender, URLSessionTaskDelegate {
    static let timeout: TimeInterval = 20
    /// An answer is a short JSON object.
    static let maxAnswerBytes = 4 * 1024

    private let url: URL
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration
    private let log: @Sendable (String) -> Void

    /// `configuration` is for the tests, which put a stand-in for the service into it.
    init(
        url: URL,
        configuration: @escaping @Sendable () -> URLSessionConfiguration = { .ephemeral },
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.url = url
        makeConfiguration = configuration
        self.log = log
    }

    func send(_ body: Data) async -> ReportOutcome {
        let configuration = makeConfiguration()
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mumcord-Mobile", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let outcome = reportOutcome(
                status: http?.statusCode ?? 0,
                body: data.prefix(Self.maxAnswerBytes),
                retryAfter: http?.value(forHTTPHeaderField: "Retry-After")
            )
            // Only the status: the answer may name what the report held.
            log("abuse report answered \(http?.statusCode ?? 0)")
            return outcome
        } catch {
            log("abuse report not sent: \(type(of: error))")
            return .notSent
        }
    }

    /// A redirect is not followed: the answer then is the redirect itself, which counts as not
    /// sent.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// Reads the service's answer (Spec 29 section 5). A `201` counts only with an id of six
/// characters of Crockford base32, which is shown to the user as it is.
func reportOutcome(status: Int, body: Data, retryAfter: String?) -> ReportOutcome {
    switch status {
    case 201:
        struct Created: Decodable { let id: String }
        guard let id = try? JSONDecoder().decode(Created.self, from: body).id, reportIdValid(id) else { return .notSent }
        return .sent(id: id)
    case 400: return .refused
    case 413: return .tooLarge
    case 429:
        let seconds = retryAfter.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0 >= 0 ? $0 : nil }
        return .rateLimited(retryAfter: seconds)
    default: return .notSent
    }
}

/// Six characters of `0-9` and `A-Z` without `I`, `L`, `O` and `U`.
func reportIdValid(_ id: String) -> Bool {
    id.count == 6 && id.allSatisfy { $0.isASCII && ($0.isNumber || ($0.isUppercase && !"ILOU".contains($0))) }
}

/// How many reports the app sends before it waits (issue #56: five in ten minutes), and the wait
/// the service asked for after a `429`. Kept in memory only: the app keeps no list of reports
/// (FR-29.7), so the count starts again with the app.
struct ReportLimiter: Equatable {
    static let maxReports = 5
    static let window: TimeInterval = 10 * 60

    private var sent: [Date] = []
    private var waitUntil: Date?

    /// Whether a report may go out at `now`.
    func allows(at now: Date) -> Bool {
        if let waitUntil, now < waitUntil { return false }
        return sent.count { now.timeIntervalSince($0) < Self.window } < Self.maxReports
    }

    mutating func record(at now: Date) {
        sent = sent.filter { now.timeIntervalSince($0) < Self.window } + [now]
    }

    /// After a `429`: no report before the service's time, or a minute when it named none.
    mutating func rateLimited(at now: Date, retryAfter: Int?) {
        waitUntil = now.addingTimeInterval(TimeInterval(retryAfter ?? 60))
    }
}
