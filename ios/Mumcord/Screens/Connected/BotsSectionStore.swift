// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Remembers whether "Bots on this server" is open, across connections and restarts (FR-5.137),
/// as the desktop remembers its sections. It stays on the phone.
protocol BotsSectionStore: AnyObject {
    var open: Bool { get set }
}

/// For tests and the debug launches: forgets with the process.
final class InMemoryBotsSectionStore: BotsSectionStore {
    var open: Bool

    init(open: Bool = false) {
        self.open = open
    }
}

final class UserDefaultsBotsSectionStore: BotsSectionStore {
    private static let keyOpen = "channels.bots_open"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var open: Bool {
        get { defaults.bool(forKey: Self.keyOpen) }
        set { defaults.set(newValue, forKey: Self.keyOpen) }
    }
}
