// SPDX-License-Identifier: AGPL-3.0-only

import UIKit

/// Asks iOS for a short time in the background so a file download that runs when the app
/// leaves the front can finish (FR-5.112). During a voice session the background audio keeps
/// the whole session running anyway; without one iOS gives the app about half a minute, after
/// which the download ends as "The connection was lost" and can be tried again.
@MainActor
final class BackgroundFinish {
    private var task = UIBackgroundTaskIdentifier.invalid

    static func begin() -> BackgroundFinish {
        let finish = BackgroundFinish()
        // When the time is up the task only has to be given back; the engine notices the stop.
        finish.task = UIApplication.shared.beginBackgroundTask(withName: "file download") { [weak finish] in
            MainActor.assumeIsolated { finish?.end() }
        }
        return finish
    }

    /// Gives the time back; a second call does nothing.
    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
