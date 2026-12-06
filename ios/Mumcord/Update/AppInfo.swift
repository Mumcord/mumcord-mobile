// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The repository of the app: its source code (AGPL-3.0) and its releases.
let repositoryURL = "https://github.com/Mumcord/mumcord-mobile"

/// A release version `X.Y.Z` as the release tags `vX.Y.Z` name it (scripts/release-version.sh).
/// Anything else, such as the `0.0.0-dryrun+…` of a test build, is no release version.
struct ReleaseVersion: Comparable, Hashable, CustomStringConvertible, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    static func < (lhs: ReleaseVersion, rhs: ReleaseVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    /// The release tag of this version.
    var tag: String { "v\(self)" }

    /// Reads `X.Y.Z`: numbers of at most nine digits without leading zeros; nil for anything else.
    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard (1...9).contains(part.count),
                  part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  part == "0" || part.first != "0",
                  let number = Int(part)
            else { return nil }
            numbers.append(number)
        }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2])
    }

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Reads a release tag `vX.Y.Z`; nil for anything else.
    init?(tag: String) {
        guard tag.hasPrefix("v") else { return nil }
        self.init(String(tag.dropFirst()))
    }
}

/// What the About screen names and what the update check compares with.
struct AppInfo: Equatable, Sendable {
    /// The version of the build (`CFBundleShortVersionString`); a release build has the version of its tag.
    let appVersion: String
    /// The engine inside the bridge library and its pinned reference.
    let engineVersion: String
    /// A debug build: it never checks for updates, whatever its version says.
    let debuggable: Bool
    /// The TestFlight page of the app (FR-5.102), from the build configuration; nil while none is
    /// configured, and then the update notice has no action.
    let testFlightURL: URL?

    init(appVersion: String, engineVersion: String, debuggable: Bool, testFlightURL: URL? = nil) {
        self.appVersion = appVersion
        self.engineVersion = engineVersion
        self.debuggable = debuggable
        self.testFlightURL = testFlightURL
    }

    /// The version of a published release build; nil for debug and test builds.
    var releaseVersion: ReleaseVersion? { debuggable ? nil : ReleaseVersion(appVersion) }

    /// The source code of exactly this build where it has a tag, otherwise the repository.
    var sourceURL: URL {
        URL(string: releaseVersion.map { "\(repositoryURL)/tree/\($0.tag)" } ?? repositoryURL)!
    }

    /// The Info.plist key that carries the TestFlight page; its value is the build setting
    /// `MUMCORD_TESTFLIGHT_URL` (project.yml), empty unless the build sets it.
    static let testFlightKey = "MumcordTestFlightURL"

    /// Reads the TestFlight page of the build: only an `https` address counts.
    static func testFlightURL(_ value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces),
              let url = URL(string: text),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
