// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// What the update check remembers between starts: when it last asked, the newer release it
/// found and the version whose notice the user closed. The switch itself is an engine setting
/// (`update_check`), like the other settings.
protocol UpdateStore: AnyObject {
    var lastCheck: Date? { get set }
    var available: AvailableUpdate? { get set }
    var dismissed: ReleaseVersion? { get set }
}

final class InMemoryUpdateStore: UpdateStore {
    var lastCheck: Date?
    var available: AvailableUpdate?
    var dismissed: ReleaseVersion?

    init(lastCheck: Date? = nil, available: AvailableUpdate? = nil, dismissed: ReleaseVersion? = nil) {
        self.lastCheck = lastCheck
        self.available = available
        self.dismissed = dismissed
    }
}

final class UserDefaultsUpdateStore: UpdateStore {
    private static let keyLastCheck = "update.last_check"
    private static let keyAvailable = "update.available_version"
    private static let keyDismissed = "update.dismissed_version"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastCheck: Date? {
        get { defaults.object(forKey: Self.keyLastCheck) as? Date }
        set { defaults.set(newValue, forKey: Self.keyLastCheck) }
    }

    var available: AvailableUpdate? {
        get { defaults.string(forKey: Self.keyAvailable).flatMap { ReleaseVersion($0) }.map(AvailableUpdate.init) }
        set { defaults.set(newValue?.version.description, forKey: Self.keyAvailable) }
    }

    var dismissed: ReleaseVersion? {
        get { defaults.string(forKey: Self.keyDismissed).flatMap { ReleaseVersion($0) } }
        set { defaults.set(newValue?.description, forKey: Self.keyDismissed) }
    }
}
