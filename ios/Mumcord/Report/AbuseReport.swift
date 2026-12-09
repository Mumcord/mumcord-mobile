// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Why a person or a message is reported (Spec 29 FR-29.3), with the names the report service
/// takes.
enum ReportReason: String, CaseIterable, Sendable {
    case spam
    case harassment
    case hate
    case sexual
    case violence
    case other
}

/// Where a reported message was written.
enum ReportChat: String, Sendable {
    case channel
    case `private`
}

/// What is reported, as the app knows it. The texts are as they came from the server and the
/// engine: `AbuseReport.make` turns them into the plain text that is sent.
struct ReportSubject: Equatable, Sendable {
    /// The reported person's session while they are on the server: their block needs it.
    var session: UInt32?
    var name: String
    var certHash: String?
    var registered: Bool
    /// Their comment as plain text, nil while it is not known.
    var comment: String? = nil
    /// The channel of a channel message, else the person's channel.
    var channel: String? = nil
    /// Nil for a person report.
    var message: ReportedMessage? = nil
}

struct ReportedMessage: Equatable, Sendable {
    /// Plain text with line breaks (`reportText` of the message's content).
    let text: String
    let sentAtMs: Int64
    let chat: ReportChat
}

/// The server the report is about: its address as entered and its name in the app.
struct ReportServer: Equatable, Sendable {
    let host: String
    let port: Int
    let name: String?
}

/// The app that sends the report.
struct ReportClient: Equatable, Sendable {
    let version: String
    let osVersion: String?
}

/// One report exactly as it goes out: the body of `POST /api/v1/abuse-reports` (Spec 29 section
/// 5). Every field is written, a missing one as `null`. Nothing in it names the reporter: no
/// name, certificate or login of theirs, and nothing from other chats (FR-29.7).
struct AbuseReport: Equatable, Encodable, Sendable {
    struct Server: Equatable, Encodable, Sendable {
        let host: String
        let port: Int
        let name: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(host, forKey: .host)
            try container.encode(port, forKey: .port)
            try container.encode(name, forKey: .name)
        }

        private enum CodingKeys: String, CodingKey { case host, port, name }
    }

    struct Target: Equatable, Encodable, Sendable {
        let name: String
        let certHash: String?
        let registered: Bool
        let comment: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(name, forKey: .name)
            try container.encode(certHash, forKey: .certHash)
            try container.encode(registered, forKey: .registered)
            try container.encode(comment, forKey: .comment)
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case certHash = "cert_hash"
            case registered
            case comment
        }
    }

    struct Message: Equatable, Encodable, Sendable {
        let text: String
        /// RFC 3339 in UTC, whole seconds.
        let sentAt: String
        let chat: ReportChat

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(text, forKey: .text)
            try container.encode(sentAt, forKey: .sentAt)
            try container.encode(chat.rawValue, forKey: .chat)
        }

        private enum CodingKeys: String, CodingKey {
            case text
            case sentAt = "sent_at"
            case chat
        }
    }

    struct Client: Equatable, Encodable, Sendable {
        let app: String
        let version: String
        let platform: String
        let osVersion: String?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(app, forKey: .app)
            try container.encode(version, forKey: .version)
            try container.encode(platform, forKey: .platform)
            try container.encode(osVersion, forKey: .osVersion)
        }

        private enum CodingKeys: String, CodingKey {
            case app
            case version
            case platform
            case osVersion = "os_version"
        }
    }

    let reason: ReportReason
    let comment: String?
    let email: String?
    let server: Server
    let channel: String?
    let target: Target
    let message: Message?
    /// A text was shortened to its limit.
    let truncated: Bool
    let client: Client

    /// The limits of section 5, in characters (Unicode code points, as the service counts).
    enum Limit {
        static let comment = 500
        static let email = 254
        static let host = 253
        static let serverName = 128
        static let channel = 128
        static let name = 128
        static let targetComment = 1000
        static let message = 2000
        static let version = 64
        static let osVersion = 128
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .version)
        try container.encode(reason.rawValue, forKey: .reason)
        try container.encode(comment, forKey: .comment)
        try container.encode(email, forKey: .email)
        try container.encode(server, forKey: .server)
        try container.encode(channel, forKey: .channel)
        try container.encode(target, forKey: .target)
        try container.encode(message, forKey: .message)
        try container.encode(truncated, forKey: .truncated)
        try container.encode(client, forKey: .client)
    }

    private enum CodingKeys: String, CodingKey {
        case version = "v"
        case reason, comment, email, server, channel, target, message, truncated, client
    }

    /// The JSON body as it is sent.
    func body() throws -> Data {
        let encoder = JSONEncoder()
        // Sorted, because the encoder does not keep the order of the keys: the same report must
        // always give the same bytes.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Builds the report from what the user chose and what the app knows (FR-29.8): every text
    /// becomes plain text and is cut to its limit with "…", which sets `truncated`. A field that
    /// is empty then is sent as `null`; the reported person's name never is.
    static func make(
        reason: ReportReason,
        comment: String,
        email: String,
        subject: ReportSubject,
        server: ReportServer,
        client: ReportClient
    ) -> AbuseReport {
        var truncated = false
        func fit(_ text: String?, _ limit: Int) -> String? {
            guard let text, !text.isEmpty else { return nil }
            let (cut, shortened) = cutToLimit(text, limit)
            if shortened { truncated = true }
            return cut
        }
        // Names and comments come from the server and may hold HTML; the message text and the
        // user's own comment are plain text already.
        let line = { (text: String?) in text.map { reportPlainText(withoutHTML($0, multiline: false), multiline: false) } }
        let lines = { (text: String?) in text.map { reportPlainText($0, multiline: true) } }
        let html = { (text: String?) in text.map { reportPlainText(withoutHTML($0, multiline: true), multiline: true) } }
        let name = fit(line(subject.name), Limit.name) ?? "?"
        let message = subject.message.map { message in
            Message(
                // A message of nothing but a picture still has a text to report.
                text: fit(lines(message.text), Limit.message) ?? reportImageWord,
                sentAt: rfc3339(message.sentAtMs),
                chat: message.chat
            )
        }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return AbuseReport(
            reason: reason,
            comment: fit(lines(comment), Limit.comment),
            email: trimmedEmail.isEmpty ? nil : trimmedEmail,
            server: Server(
                host: server.host.trimmingCharacters(in: .whitespacesAndNewlines),
                port: server.port,
                name: fit(line(server.name), Limit.serverName)
            ),
            channel: fit(line(subject.channel), Limit.channel),
            target: Target(
                name: name,
                certHash: subject.certHash.flatMap(validCertHash),
                registered: subject.registered,
                comment: fit(html(subject.comment), Limit.targetComment)
            ),
            message: message,
            truncated: truncated,
            client: Client(
                app: "mumcord-mobile",
                version: cleanVersion(client.version),
                platform: "ios",
                osVersion: client.osVersion.flatMap(cleanOsVersion)
            )
        )
    }
}

/// What a message of nothing but a picture is reported as.
let reportImageWord = "[image]"

/// An email address the report can carry: empty, or of the form `x@y.z` with exactly one `@`,
/// no spaces and at most 254 characters (FR-29.3).
func reportEmailValid(_ email: String) -> Bool {
    let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return true }
    guard trimmed.unicodeScalars.count <= AbuseReport.Limit.email,
          !trimmed.contains(where: \.isWhitespace)
    else { return false }
    let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
    guard parts.count == 2, !parts[0].isEmpty else { return false }
    let domain = parts[1].split(separator: ".", omittingEmptySubsequences: false)
    return domain.count >= 2 && domain.allSatisfy { !$0.isEmpty }
}

/// Plain text as the report carries it (FR-29.8): control characters removed, tabs as spaces.
/// `multiline` keeps line breaks; otherwise they become spaces, because a name or a channel is
/// one line. Leading and trailing white space is dropped.
func reportPlainText(_ text: String, multiline: Bool) -> String {
    let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    let scalars = unified.unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
        if scalar == "\n" { return multiline ? scalar : " " }
        if scalar == "\t" { return " " }
        return scalar.properties.generalCategory == .control ? nil : scalar
    }
    var result = String(String.UnicodeScalarView(scalars))
    if !multiline {
        result = result.replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Text from the server without its HTML: tags removed (a line break or paragraph end becomes a
/// line break where `multiline`), then entities decoded.
func withoutHTML(_ text: String, multiline: Bool) -> String {
    var plain = text
    if plain.contains("<") {
        if multiline {
            plain = plain.replacingOccurrences(of: #"<br\s*/?>|</p>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        }
        plain = plain.replacingOccurrences(of: #"<[^<>]*>"#, with: "", options: .regularExpression)
    }
    return plain.contains("&") ? decodeEntities(plain) : plain
}

/// Cuts `text` to at most `limit` code points, at the end of a whole character, with "…" as the
/// last of them. Returns the text and whether it was cut.
func cutToLimit(_ text: String, _ limit: Int) -> (String, Bool) {
    if text.unicodeScalars.count <= limit { return (text, false) }
    var kept = ""
    var count = 0
    for character in text {
        let size = character.unicodeScalars.count
        if count + size > limit - 1 { break }
        kept.append(character)
        count += size
    }
    while kept.last?.isWhitespace == true { kept.removeLast() }
    return (kept + "…", true)
}

/// A time as RFC 3339 in UTC with whole seconds, e.g. `2026-12-08T09:58:12Z`.
func rfc3339(_ milliseconds: Int64) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000))
}

/// A certificate hash as the service takes it: 40 hex digits, lowercase. Anything else is not
/// sent.
private func validCertHash(_ hash: String) -> String? {
    let lower = hash.lowercased()
    guard lower.count == 40, lower.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
    return lower
}

/// The version with only the characters the service takes (`[0-9A-Za-z.+-]`, at most 64).
private func cleanVersion(_ version: String) -> String {
    let allowed = version.filter { $0.isASCII && ($0.isLetter || $0.isNumber || ".+-".contains($0)) }
    let cut = String(allowed.prefix(AbuseReport.Limit.version))
    return cut.isEmpty ? "0" : cut
}

/// The system version as printable ASCII, at most 128 characters; nil when nothing is left.
private func cleanOsVersion(_ version: String) -> String? {
    let printable = version.filter { $0.isASCII && ($0 == " " || ($0.asciiValue.map { $0 > 0x20 && $0 < 0x7f } ?? false)) }
    let cut = String(printable.prefix(AbuseReport.Limit.osVersion)).trimmingCharacters(in: .whitespaces)
    return cut.isEmpty ? nil : cut
}

private let namedEntities: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
]

/// Decodes `&name;`, `&#123;` and `&#x7B;`; anything else stays as it is.
private func decodeEntities(_ text: String) -> String {
    var result = ""
    var rest = Substring(text)
    while let amp = rest.firstIndex(of: "&") {
        result += rest[..<amp]
        let after = rest[rest.index(after: amp)...]
        guard let semicolon = after.prefix(12).firstIndex(of: ";") else {
            result.append("&")
            rest = after
            continue
        }
        let entity = after[..<semicolon]
        var decoded: String?
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
        } else if entity.hasPrefix("#") {
            decoded = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
        } else {
            decoded = namedEntities[entity.lowercased()]
        }
        if let decoded {
            result += decoded
            rest = after[after.index(after: semicolon)...]
        } else {
            result.append("&")
            rest = after
        }
    }
    return result + rest
}

/// The version of the phone's system as the report names it, e.g. `18.2` or `18.2.1`.
func systemVersion(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
    let parts = [version.majorVersion, version.minorVersion] + (version.patchVersion > 0 ? [version.patchVersion] : [])
    return parts.map(String.init).joined(separator: ".")
}
