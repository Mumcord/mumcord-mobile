// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// A newer release the notice offers. iOS cannot install what the release carries: the notice
/// only names the version, and its action opens the TestFlight page of the build (FR-5.102).
struct AvailableUpdate: Equatable, Sendable {
    let version: ReleaseVersion

    /// The release page of this repository, as GitHub must name it.
    var pageURL: String { "\(repositoryURL)/releases/tag/\(version.tag)" }
}

/// The answer of GitHub is not a release this app can offer.
struct InvalidRelease: Error, Equatable {
    let reason: String
}

/// The few fields of the answer that are looked at. A field of another type than expected
/// makes the whole answer invalid.
private struct ReleaseFields: Decodable {
    let tagName: String?
    let draft: Bool?
    let prerelease: Bool?
    let htmlUrl: String?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case draft
        case prerelease
        case htmlUrl = "html_url"
    }
}

/// Reads the answer of `GET /repos/Mumcord/mumcord-mobile/releases/latest`. The answer is
/// untrusted: it is read as strict JSON, only the few fields used are looked at, and the release
/// must be a published, final release of this repository with a `vX.Y.Z` tag and the expected
/// page address.
func parseLatestRelease(_ json: Data) throws -> AvailableUpdate {
    let fields: ReleaseFields
    do {
        fields = try JSONDecoder().decode(ReleaseFields.self, from: json)
    } catch {
        throw InvalidRelease(reason: "not a release: \(type(of: error))")
    }
    guard fields.draft == false, fields.prerelease == false else {
        throw InvalidRelease(reason: "not a published final release")
    }
    guard let version = fields.tagName.flatMap({ ReleaseVersion(tag: $0) }) else {
        throw InvalidRelease(reason: "no vX.Y.Z tag")
    }
    let update = AvailableUpdate(version: version)
    guard fields.htmlUrl == update.pageURL else { throw InvalidRelease(reason: "unexpected release page") }
    return update
}
