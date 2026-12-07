// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Keeps a picture of the screen with the first failure of a UI test. Xcode's automatic
/// captures are off (ios/project.yml: the screen recording slowed the CI runners down); Xcode
/// still attaches the app's view hierarchy to a failure, and this adds what the screen showed.
/// The bundle's principal class: XCTest creates it once when the bundle loads.
@objc(FailureEvidence)
final class FailureEvidence: NSObject, XCTestObservation {
    private var testWithEvidence: XCTestCase?

    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    func testCase(_ testCase: XCTestCase, didRecord issue: XCTIssue) {
        // One picture per test; later failures are usually follow-ups of the first.
        guard testWithEvidence !== testCase else { return }
        testWithEvidence = testCase
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "failure-screen"
        screenshot.lifetime = .keepAlways
        testCase.add(screenshot)
    }
}
