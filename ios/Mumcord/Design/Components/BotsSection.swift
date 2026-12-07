// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// Head of "Bots on this server (N)" below the channel tree (desktop `.bots-section`): a section
/// title that folds the list. `expanded` nil shows no chevron (a search decides); `toggleLabel` is
/// what VoiceOver names the tap, such as "Expand".
struct MumcordBotsHeader: View {
    let title: String
    let expanded: Bool?
    var toggleLabel = ""
    let onToggle: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: MumcordSpace.s2) {
                if let expanded {
                    MumcordIcon(icon: MumcordIcons.chevronDown, label: nil, tint: theme.colors.textMuted, size: 20)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                }
                LineText(title.uppercased(), style: .section, color: theme.colors.textMuted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: MumcordSize.touchVisual)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(expanded == nil)
        .padding(.top, MumcordSpace.s3)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(expanded == nil ? "" : toggleLabel)
    }
}

/// A bot under "Bots on this server" (`.bot-row`): avatar, name with the "Bot" pill, and below it
/// `what`, the line with its channel and what it does. VoiceOver reads it as one button.
struct MumcordBotRow: View {
    let name: String
    let initials: String
    let colorSlot: Int
    let badgeLabel: String
    let what: String
    var talking = false
    let action: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: MumcordSpace.s3) {
                MumcordAvatar(initials: initials, colorSlot: colorSlot, talking: talking)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: MumcordSpace.s1) {
                        LineText(name, style: .body, color: theme.colors.textSecondary)
                        MumcordBotBadge(label: badgeLabel)
                    }
                    if !what.isEmpty {
                        LineText(what, style: .caption, color: theme.colors.textMuted)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 6)
            .padding(.trailing, MumcordSpace.s2)
            .padding(.vertical, MumcordSpace.s1)
            .frame(minHeight: MumcordSize.touchVisual)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
