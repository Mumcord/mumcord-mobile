// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation

/// The About screen, its licences and the update notice (FR-5.100, FR-5.102). The update switch
/// is the engine setting `update_check`; without an update checker (tests, previews) nothing is
/// checked.
@MainActor
@Observable
final class AboutController {
    let info: AppInfo
    private(set) var licences = Licences.notRead
    /// The switch as the engine last reported it.
    private var enabled = false

    @ObservationIgnored private let updates: UpdateChecker?
    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let notices: NoticesSource
    @ObservationIgnored private let log: @Sendable (String) -> Void

    init(
        info: AppInfo,
        updates: UpdateChecker?,
        store: SessionStore,
        notices: NoticesSource,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.info = info
        self.updates = updates
        self.store = store
        self.notices = notices
        self.log = log
        let states = store.states()
        Task { [weak self] in
            for await state in states {
                guard let self else { return }
                let on = state.mobileSettings?.updateCheck == true
                if on != self.enabled { self.enabled = on }
            }
        }
    }

    /// The release the notices offer, on the server list and on the About screen.
    var update: AvailableUpdate? {
        guard let updates else { return nil }
        return updateNotice(
            installed: updates.installed,
            enabled: enabled,
            available: updates.available,
            dismissed: updates.dismissed
        )
    }

    var uiState: AboutUiState {
        AboutUiState(
            appVersion: info.appVersion,
            engineVersion: info.engineVersion,
            sourceURL: info.sourceURL,
            update: update,
            testFlightURL: info.testFlightURL
        )
    }

    /// Called whenever the app comes to the front; the checker decides whether a check is due.
    func checkIfDue() {
        guard let updates else { return }
        let store = store
        Task {
            // The switch as saved now, not as last reported: the check may run before any state.
            guard let on = await store.mobileSettings()?.updateCheck else { return }
            await updates.checkIfDue(enabled: on)
        }
    }

    func dismissUpdate() {
        guard let version = update?.version else { return }
        updates?.dismiss(version)
    }

    /// Reads the notices the first time the licences open, and again after a failure.
    func loadLicences() {
        switch licences {
        case .loaded, .loading: return
        case .notRead, .failed: break
        }
        licences = .loading
        let notices = notices
        let log = log
        Task {
            let blocks = await Task.detached { () -> [NoticeBlock]? in
                do {
                    return noticeBlocks(try notices.read())
                } catch {
                    log("third-party notices unreadable: \(type(of: error))")
                    return nil
                }
            }.value
            licences = blocks.map { .loaded($0) } ?? .failed
        }
    }
}
