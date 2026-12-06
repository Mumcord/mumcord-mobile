// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation

/// At most one check a day (FR-5.102).
let checkInterval: TimeInterval = 24 * 60 * 60

/// A check is due a day after the last one. A clock set back before the last check counts as
/// due, so a wrong date cannot stop the checks for good.
func isCheckDue(now: Date, lastCheck: Date?) -> Bool {
    guard let lastCheck else { return true }
    return now < lastCheck || now.timeIntervalSince(lastCheck) >= checkInterval
}

/// The release the notice offers: only with the switch on, only in a release build, only when
/// it is newer than the installed version and only until the user closed its notice.
func updateNotice(
    installed: ReleaseVersion?,
    enabled: Bool,
    available: AvailableUpdate?,
    dismissed: ReleaseVersion?
) -> AvailableUpdate? {
    guard let available, let installed, enabled,
          available.version > installed, available.version != dismissed
    else { return nil }
    return available
}

/// The iOS update check (FR-5.102): when the app comes to the front, at most once a day and only
/// with the switch on, it asks GitHub for the latest release. It runs in the open app only, so
/// nothing wakes the phone for it (FR-5.43); a newer release is shown as a notice whose action
/// opens the TestFlight page of the build. Nothing is downloaded or installed by the app.
///
/// Debug and test builds never ask: `AppInfo.releaseVersion` is nil for them.
@MainActor
@Observable
final class UpdateChecker {
    /// The newest release found so far, newer or not; see `updateNotice`.
    private(set) var available: AvailableUpdate?
    /// The version whose notice the user closed.
    private(set) var dismissed: ReleaseVersion?

    let installed: ReleaseVersion?
    @ObservationIgnored private let source: ReleaseSource
    @ObservationIgnored private let store: UpdateStore
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private var running = false

    init(
        info: AppInfo,
        source: ReleaseSource,
        store: UpdateStore,
        clock: @escaping () -> Date = Date.init,
        log: @escaping (String) -> Void = { _ in }
    ) {
        installed = info.releaseVersion
        self.source = source
        self.store = store
        self.clock = clock
        self.log = log
        available = store.available
        dismissed = store.dismissed
    }

    /// Asks GitHub when a check is due. A failed check counts as a check: a phone without a
    /// connection does not try again on every start, and the next try is the next day.
    func checkIfDue(enabled: Bool) async {
        guard enabled, installed != nil, !running else { return }
        let now = clock()
        guard isCheckDue(now: now, lastCheck: store.lastCheck) else { return }
        // A second return to the front while a check runs does not start another one.
        running = true
        defer { running = false }
        store.lastCheck = now
        let found: AvailableUpdate
        do {
            found = try parseLatestRelease(try await source.latestReleaseJSON())
        } catch {
            // Only the kind of failure: an address or an answer could name the network.
            log("update check failed: \(failureKind(error))")
            return
        }
        store.available = found
        available = found
    }

    /// The user closed the notice of `version`; it comes back only for a newer one.
    func dismiss(_ version: ReleaseVersion) {
        store.dismissed = version
        dismissed = version
    }
}

/// The kind of a failure for the log: its type, or the domain and code of a Foundation error,
/// never its description, which may name an address.
func failureKind(_ error: Error) -> String {
    if let url = error as? URLError { return "URLError \(url.code.rawValue)" }
    let kind = type(of: error)
    guard kind == NSError.self else { return String(describing: kind) }
    let ns = error as NSError
    return "\(ns.domain) \(ns.code)"
}
