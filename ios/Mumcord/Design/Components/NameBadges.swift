// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// The badge after a person's name, as on the desktop. `label` is what VoiceOver reads, merged
/// with the name.
enum MumcordNameBadge: Equatable {
    /// The Mumcord logo for someone who uses Mumcord (FR-1.61, FR-5.138).
    case mumcord(label: String)
    /// The "Bot" pill (desktop issue #458).
    case bot(label: String)

    /// What VoiceOver reads for it.
    var label: String {
        switch self {
        case .mumcord(let label), .bot(let label): label
        }
    }
}

/// Draws a `MumcordNameBadge`.
struct MumcordNameBadgeView: View {
    let badge: MumcordNameBadge

    var body: some View {
        switch badge {
        case .mumcord(let label): MumcordUsesMumcordBadge(label: label)
        case .bot(let label): MumcordBotBadge(label: label)
        }
    }
}

/// The "Bot" pill next to a bot's name (`.bot-badge`): a small robot and the word in capitals on
/// a light accent, readable on dark and light.
struct MumcordBotBadge: View {
    let label: String
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            MumcordIcon(icon: MumcordIcons.bot, label: nil, tint: theme.colors.text, size: 11)
            LineText(label.uppercased(), style: TextToken.caption.with(size: 10, weight: 700), color: theme.colors.text)
        }
        .padding(.horizontal, 5)
        // The strength of the desktop's `.bot-badge` background.
        .background(theme.colors.accent.opacity(0.22), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// The Mumcord badge next to the name of someone who uses Mumcord (`.mumcord-badge`): the app
/// icon in miniature on its violet tile, the same on dark and light. A phone has no tooltip, so
/// VoiceOver reads `label` ("Uses Mumcord") with the name.
struct MumcordUsesMumcordBadge: View {
    let label: String
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 13

    var body: some View {
        Image("MumcordBadge")
            .resizable()
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}
