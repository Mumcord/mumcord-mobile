// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

extension PersonBadge {
    /// The badge after the name, or nil for none.
    var nameBadge: MumcordNameBadge? {
        switch self {
        case .none: nil
        case .mumcord: .mumcord(label: Strings.mumcordBadge)
        case .bot: .bot(label: Strings.botBadge)
        }
    }
}

/// What a bot does in the desktop's wording ("Relay", "Chat history"); a module the app does not
/// know is shown as the bot sent it (lowercase letters, digits, `-` and `.`, checked by the engine).
func botModuleNames(_ modules: [String]) -> [String] {
    modules.map { module in
        switch module {
        case "peer": Strings.botModulePeer
        case "music": Strings.botModuleMusic
        case "history": Strings.botModuleHistory
        case "webhook": Strings.botModuleWebhook
        default: module
        }
    }
}

let botLineSeparator = " · "

/// The line of a bot under "Bots on this server": its channel first, so it is never cut off, then
/// what it does, for example "in Lobby · Relay · Chat history". Names are untrusted and only ever
/// drawn as plain text.
func botLine(channelName: String?, modules: [String]) -> String {
    ((channelName.map { [Strings.botsInChannel($0)] } ?? []) + botModuleNames(modules)).joined(separator: botLineSeparator)
}
