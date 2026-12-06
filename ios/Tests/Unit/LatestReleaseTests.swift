// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

@testable import Mumcord

/// Reading the untrusted answer of GitHub's latest-release API (FR-5.102).
final class LatestReleaseTests: XCTestCase {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    private func parse(_ text: String) throws -> AvailableUpdate {
        try parseLatestRelease(Data(text.utf8))
    }

    func testAPublishedReleaseIsOffered() throws {
        XCTAssertEqual(try parseLatestRelease(releaseJSON("0.3.0")).version, ReleaseVersion(major: 0, minor: 3, patch: 0))
    }

    func testDraftsPrereleasesAndOtherTagsAreRefused() {
        let valid = text(releaseJSON("0.3.0"))
        let refused = [
            text(releaseJSON("0.3.0", draft: true)),
            text(releaseJSON("0.3.0", prerelease: true)),
            valid.replacingOccurrences(of: "\"prerelease\":false", with: "\"prerelease\":\"false\""),
            valid.replacingOccurrences(of: "\"tag_name\":\"v0.3.0\"", with: "\"tag_name\":\"v0.3.0-rc1\""),
            valid.replacingOccurrences(of: "\"tag_name\":\"v0.3.0\"", with: "\"tag_name\":\"0.3.0\""),
            text(releaseJSON("0.3.0", page: "https://github.com/someone/else/releases/tag/v0.3.0")),
            valid.replacingOccurrences(of: "\"draft\":false,", with: ""),
        ]
        for json in refused {
            XCTAssertThrowsError(try parse(json), json) { XCTAssertTrue($0 is InvalidRelease) }
        }
    }

    func testOnlyStrictJSONIsRead() {
        let valid = text(releaseJSON("0.3.0"))
        let refused = [
            "",
            "[]",
            "not json",
            "{'tag_name': 'v0.3.0'}",
            String(valid.dropLast(2)),
            valid + "{}",
            valid.replacingOccurrences(of: "\"tag_name\"", with: "tag_name"),
            valid.replacingOccurrences(of: "\"draft\":false", with: "\"draft\":0"),
        ]
        for json in refused {
            XCTAssertThrowsError(try parse(json), json) { XCTAssertTrue($0 is InvalidRelease) }
        }
    }

    func testUnknownFieldsAreSkipped() throws {
        let json = text(releaseJSON("0.3.0"))
            .replacingOccurrences(of: "{", with: "{\"body\": \"notes\", \"author\": {\"login\": \"x\", \"ids\": [1, 2]}, ")
        XCTAssertEqual(try parse(json).version, ReleaseVersion(major: 0, minor: 3, patch: 0))
    }
}
