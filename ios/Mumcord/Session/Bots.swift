// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

extension Person {
    /// A bot that never talks, such as the relay (desktop issue #458). As on the desktop it is
    /// listed only under "Bots on this server", never in the channel list, the voice view or a
    /// people count.
    var isHiddenBot: Bool { bot?.voice == false }
}

/// The bots on the server: those listed nowhere else first, then by name (the desktop's order).
func serverBots(_ people: some Collection<Person>) -> [Person] {
    people.filter { $0.bot != nil }.sorted { a, b in
        if a.isHiddenBot != b.isHiddenBot { return a.isHiddenBot }
        let names = a.name.caseInsensitiveCompare(b.name)
        if names != .orderedSame { return names == .orderedAscending }
        return a.session < b.session
    }
}
