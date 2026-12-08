// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import XCTest
@testable import Mumcord

private let knownHash = "0123456789abcdef0123456789abcdef01234567"
private let server = ReportServer(host: "voice.example.org", port: 64738, name: "Example Voice")
private let client = ReportClient(version: "0.2.0", osVersion: "18.2")

private func json(_ report: AbuseReport) throws -> NSDictionary {
    try XCTUnwrap(JSONSerialization.jsonObject(with: report.body()) as? NSDictionary)
}

/// The report as it goes out: the wire contract of Spec 29 section 5 and the plain text rules
/// of FR-29.8.
final class AbuseReportTests: XCTestCase {
    func testAMessageReportIsTheJsonOfTheSpecExample() throws {
        let report = AbuseReport.make(
            reason: .harassment,
            comment: "Keeps sending this to everyone.",
            email: "me@example.org",
            subject: ReportSubject(
                session: 6,
                name: "SomeUser",
                certHash: knownHash,
                registered: false,
                comment: "Their profile comment, as plain text",
                channel: "Lobby",
                message: ReportedMessage(text: "The reported message", sentAtMs: 1_796_723_892_000, chat: .channel)
            ),
            server: server,
            client: client
        )
        let expected: NSDictionary = [
            "v": 1,
            "reason": "harassment",
            "comment": "Keeps sending this to everyone.",
            "email": "me@example.org",
            "server": ["host": "voice.example.org", "port": 64738, "name": "Example Voice"],
            "channel": "Lobby",
            "target": [
                "name": "SomeUser",
                "cert_hash": knownHash,
                "registered": false,
                "comment": "Their profile comment, as plain text",
            ],
            "message": ["text": "The reported message", "sent_at": "2026-12-08T09:58:12Z", "chat": "channel"],
            "truncated": false,
            "client": ["app": "mumcord-mobile", "version": "0.2.0", "platform": "ios", "os_version": "18.2"],
        ]
        XCTAssertEqual(try json(report), expected)
    }

    func testAPersonReportSendsNullForTheMessageAndEveryEmptyField() throws {
        let report = AbuseReport.make(
            reason: .spam,
            comment: "  ",
            email: "",
            subject: ReportSubject(session: 6, name: "Guest", certHash: nil, registered: false),
            server: ReportServer(host: "10.0.0.2", port: 1234, name: nil),
            client: ReportClient(version: "0.2.0", osVersion: nil)
        )
        let body = try json(report)
        XCTAssertEqual(body["message"] as? NSNull, NSNull())
        XCTAssertEqual(body["comment"] as? NSNull, NSNull())
        XCTAssertEqual(body["email"] as? NSNull, NSNull())
        XCTAssertEqual(body["channel"] as? NSNull, NSNull())
        let target = try XCTUnwrap(body["target"] as? NSDictionary)
        XCTAssertEqual(target, ["name": "Guest", "cert_hash": NSNull(), "registered": false, "comment": NSNull()])
        XCTAssertEqual(body["server"] as? NSDictionary, ["host": "10.0.0.2", "port": 1234, "name": NSNull()])
        XCTAssertEqual((body["client"] as? NSDictionary)?["os_version"] as? NSNull, NSNull())
        XCTAssertEqual(body.allKeys.count, 10)
    }

    func testTextsOverTheirLimitAreCutWithAnEllipsisAndMarked() throws {
        // An emoji is one character, as the service counts: code points.
        let long = String(repeating: "a", count: 1998) + "👍🏽 and more"
        let report = AbuseReport.make(
            reason: .other,
            comment: String(repeating: "c", count: 600),
            email: "",
            subject: ReportSubject(
                session: nil,
                name: String(repeating: "n", count: 200),
                certHash: nil,
                registered: false,
                message: ReportedMessage(text: long, sentAtMs: 0, chat: .private)
            ),
            server: server,
            client: client
        )
        let text = try XCTUnwrap(report.message?.text)
        XCTAssertLessThanOrEqual(text.unicodeScalars.count, 2000)
        // The skin tone is not split from its hand: the whole character goes.
        XCTAssertEqual(text, String(repeating: "a", count: 1998) + "…")
        XCTAssertEqual(report.comment?.unicodeScalars.count, 500)
        XCTAssertTrue(report.comment?.hasSuffix("…") == true)
        XCTAssertEqual(report.target.name.unicodeScalars.count, 128)
        XCTAssertTrue(report.truncated)
        XCTAssertEqual(try json(report)["truncated"] as? Bool, true)
        XCTAssertEqual(report.message?.sentAt, "1970-01-01T00:00:00Z")
        XCTAssertEqual(report.message?.chat, .private)
    }

    func testTextsWithinTheirLimitsAreNotMarked() {
        let report = AbuseReport.make(
            reason: .hate,
            comment: String(repeating: "c", count: 500),
            email: "",
            subject: ReportSubject(
                session: nil,
                name: "Anna",
                certHash: nil,
                registered: true,
                message: ReportedMessage(text: String(repeating: "m", count: 2000), sentAtMs: 0, chat: .channel)
            ),
            server: server,
            client: client
        )
        XCTAssertFalse(report.truncated)
        XCTAssertEqual(report.message?.text.count, 2000)
    }

    func testHtmlAndControlCharactersFromTheServerArriveAsPlainText() {
        let report = AbuseReport.make(
            reason: .sexual,
            comment: "Line one\nline <two>\u{7}",
            email: "",
            subject: ReportSubject(
                session: 1,
                name: "<b>Bad</b> &amp; Co\u{0}\n",
                certHash: nil,
                registered: false,
                comment: "<p>Hi&nbsp;<i>there</i></p><p>&#x41;&#66;&lt;3</p>",
                channel: "<span>Lob\tby</span>",
                message: ReportedMessage(text: "a\r\nb\u{1B}c", sentAtMs: 0, chat: .channel)
            ),
            server: ReportServer(host: "host", port: 1, name: "<i>Night</i>"),
            client: client
        )
        XCTAssertEqual(report.target.name, "Bad & Co")
        XCTAssertEqual(report.target.comment, "Hi there\nAB<3")
        XCTAssertEqual(report.channel, "Lob by")
        XCTAssertEqual(report.server.name, "Night")
        // Plain text the user typed or the engine already made plain keeps what looks like markup.
        XCTAssertEqual(report.comment, "Line one\nline <two>")
        XCTAssertEqual(report.message?.text, "a\nbc")
        XCTAssertFalse(report.truncated)
    }

    func testOnlyAFortyDigitHexCertificateHashIsSentInLowercase() {
        let make = { (certHash: String?) in
            AbuseReport.make(
                reason: .spam,
                comment: "",
                email: "",
                subject: ReportSubject(session: nil, name: "A", certHash: certHash, registered: false),
                server: server,
                client: client
            ).target.certHash
        }
        XCTAssertEqual(make(knownHash.uppercased()), knownHash)
        XCTAssertNil(make("hash-anna"))
        XCTAssertNil(make(String(knownHash.dropLast())))
        XCTAssertNil(make(nil))
    }

    func testTheClientFieldsKeepOnlyWhatTheServiceTakes() {
        let report = AbuseReport.make(
            reason: .spam,
            comment: "",
            email: "",
            subject: ReportSubject(session: nil, name: "A", certHash: nil, registered: false),
            server: server,
            client: ReportClient(version: "0.0.0-dryrun+abc def", osVersion: "18.2\u{0}")
        )
        XCTAssertEqual(report.client.version, "0.0.0-dryrun+abcdef")
        XCTAssertEqual(report.client.osVersion, "18.2")
        XCTAssertEqual(systemVersion(OperatingSystemVersion(majorVersion: 18, minorVersion: 2, patchVersion: 0)), "18.2")
        XCTAssertEqual(systemVersion(OperatingSystemVersion(majorVersion: 18, minorVersion: 2, patchVersion: 1)), "18.2.1")
    }

    func testTheEmailMustBeEmptyOrOfTheFormNameAtDomain() {
        XCTAssertTrue(reportEmailValid(""))
        XCTAssertTrue(reportEmailValid(" me@example.org "))
        XCTAssertFalse(reportEmailValid("me@example"))
        XCTAssertFalse(reportEmailValid("me@@example.org"))
        XCTAssertFalse(reportEmailValid("me@exa mple.org"))
        XCTAssertFalse(reportEmailValid("@example.org"))
        XCTAssertFalse(reportEmailValid("me@example."))
        XCTAssertFalse(reportEmailValid(String(repeating: "a", count: 250) + "@b.cd"))
    }

    func testAMessageBecomesItsTextWithLinksQuotesAndPictures() {
        let link = SafeLink(url: "https://spam.example/x", host: "spam.example", kind: .web, misleading: true)
        let content = MessageContent(
            reply: nil,
            blocks: [
                .paragraph(spans: [span("Buy "), span("here", link: link), span("\nnow")]),
                .quote(spans: [span("one\ntwo")]),
                .code(text: "let a = 1"),
                .image(image: .embedded(imageId: "i", mime: "image/png", width: 1, height: 1, byteLen: 1, animated: false)),
            ],
            truncated: false
        )
        XCTAssertEqual(reportText(content), "Buy here (https://spam.example/x)\nnow\n> one\n> two\nlet a = 1\n[image]")
    }

    func testTheAnswerOfTheServiceIsRead() {
        let created = Data(#"{"id":"7KQ2XD","received_at":"2026-12-08T10:15:00Z"}"#.utf8)
        XCTAssertEqual(reportOutcome(status: 201, body: created, retryAfter: nil), .sent(id: "7KQ2XD"))
        // An id the service never gives is not shown.
        let odd = Data(#"{"id":"<b>x</b>"}"#.utf8)
        XCTAssertEqual(reportOutcome(status: 201, body: odd, retryAfter: nil), .notSent)
        XCTAssertEqual(reportOutcome(status: 201, body: Data("{}".utf8), retryAfter: nil), .notSent)
        XCTAssertEqual(reportOutcome(status: 400, body: Data(#"{"errors":["x"]}"#.utf8), retryAfter: nil), .refused)
        XCTAssertEqual(reportOutcome(status: 413, body: Data(), retryAfter: nil), .tooLarge)
        XCTAssertEqual(reportOutcome(status: 429, body: Data(), retryAfter: "42"), .rateLimited(retryAfter: 42))
        XCTAssertEqual(reportOutcome(status: 429, body: Data(), retryAfter: "soon"), .rateLimited(retryAfter: nil))
        XCTAssertEqual(reportOutcome(status: 500, body: Data(), retryAfter: nil), .notSent)
        XCTAssertEqual(reportOutcome(status: 302, body: Data(), retryAfter: nil), .notSent)
        XCTAssertTrue(reportIdValid("0123AZ"))
        XCTAssertFalse(reportIdValid("ILOU12"))
        XCTAssertFalse(reportIdValid("7kq2xd"))
    }

    func testTheAppSendsAtMostFiveReportsInTenMinutesAndWaitsAfterATooMany() {
        let start = Date(timeIntervalSince1970: 1000)
        var limiter = ReportLimiter()
        for minute in 0..<5 {
            XCTAssertTrue(limiter.allows(at: start.addingTimeInterval(TimeInterval(minute * 60))))
            limiter.record(at: start.addingTimeInterval(TimeInterval(minute * 60)))
        }
        XCTAssertFalse(limiter.allows(at: start.addingTimeInterval(5 * 60)))
        XCTAssertTrue(limiter.allows(at: start.addingTimeInterval(10 * 60)))
        limiter.rateLimited(at: start.addingTimeInterval(20 * 60), retryAfter: 30)
        XCTAssertFalse(limiter.allows(at: start.addingTimeInterval(20 * 60 + 29)))
        XCTAssertTrue(limiter.allows(at: start.addingTimeInterval(20 * 60 + 30)))
    }

    func testOnlyAnHttpsAddressOfTheBuildCounts() {
        XCTAssertEqual(
            ReportAddress.https("https://crash.mumcord.app/api/v1/abuse-reports")?.absoluteString,
            "https://crash.mumcord.app/api/v1/abuse-reports"
        )
        XCTAssertNil(ReportAddress.https("http://crash.mumcord.app/api/v1/abuse-reports"))
        XCTAssertNil(ReportAddress.https(""))
        XCTAssertNil(ReportAddress.https(nil))
    }
}

private func span(_ text: String, link: SafeLink? = nil) -> Span {
    Span(text: text, bold: false, italic: false, underline: false, strikethrough: false, code: false, link: link, mention: false)
}

/// The HTTP request itself, against a stand-in for the report service inside the URL loading
/// system: nothing leaves the test.
final class HTTPAbuseReportSenderTests: XCTestCase {
    private let url = URL(string: "https://reports.test/api/v1/abuse-reports")!

    override func tearDown() {
        StubService.reset()
        super.tearDown()
    }

    private func sender() -> HTTPAbuseReportSender {
        HTTPAbuseReportSender(url: url, configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [StubService.self]
            return configuration
        })
    }

    func testTheReportIsPostedAsJsonAndTheNumberRead() async throws {
        StubService.answer = .status(201, headers: [:], body: #"{"id":"7KQ2XD","received_at":"2026-12-08T10:15:00Z"}"#)
        let body = Data(#"{"v":1}"#.utf8)
        let outcome = await sender().send(body)
        XCTAssertEqual(outcome, .sent(id: "7KQ2XD"))
        let request = try XCTUnwrap(StubService.requests.first)
        XCTAssertEqual(StubService.requests.count, 1)
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.contentType, "application/json")
        XCTAssertNil(request.cookie)
        XCTAssertEqual(request.body, body)
    }

    func testTooManyReportsPassTheWaitOfTheService() async {
        StubService.answer = .status(429, headers: ["Retry-After": "17"], body: #"{"error":"rate limited"}"#)
        let outcome = await sender().send(Data("{}".utf8))
        XCTAssertEqual(outcome, .rateLimited(retryAfter: 17))
    }

    func testWithoutANetworkTheReportIsNotSentAndNotTriedAgain() async {
        StubService.answer = .failure(URLError(.notConnectedToInternet))
        let outcome = await sender().send(Data("{}".utf8))
        XCTAssertEqual(outcome, .notSent)
        XCTAssertEqual(StubService.requests.count, 1)
    }

    func testARedirectIsNotFollowed() async {
        StubService.answer = .redirect(to: URL(string: "https://elsewhere.test/")!)
        let outcome = await sender().send(Data("{}".utf8))
        XCTAssertEqual(outcome, .notSent)
        XCTAssertEqual(StubService.requests.map(\.url), [url])
    }
}

/// Answers every request of a session it is put into; records what was asked.
private final class StubService: URLProtocol {
    enum Answer {
        case status(Int, headers: [String: String], body: String)
        case failure(URLError)
        case redirect(to: URL)
    }

    struct Seen {
        let url: URL?
        let method: String?
        let contentType: String?
        let cookie: String?
        let body: Data?
    }

    private static let lock = NSLock()
    private static var _answer = Answer.status(500, headers: [:], body: "")
    private static var _requests: [Seen] = []

    static var answer: Answer {
        get { lock.withLock { _answer } }
        set { lock.withLock { _answer = newValue } }
    }

    static var requests: [Seen] { lock.withLock { _requests } }

    static func reset() {
        lock.withLock {
            _answer = .status(500, headers: [:], body: "")
            _requests = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let seen = Seen(
            url: request.url,
            method: request.httpMethod,
            contentType: request.value(forHTTPHeaderField: "Content-Type"),
            cookie: request.value(forHTTPHeaderField: "Cookie"),
            body: request.httpBody ?? request.httpBodyStream.map(readAll)
        )
        Self.lock.withLock { Self._requests.append(seen) }
        guard let url = request.url else { return }
        switch Self.answer {
        case .status(let code, let headers, let body):
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .redirect(let target):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            var next = URLRequest(url: target)
            next.httpMethod = "POST"
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

private func readAll(_ stream: InputStream) -> Data {
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}
