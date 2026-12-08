// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// A link preview card under a message (desktop `.link-preview`, FR-5.139, FR-5.140): the site,
/// the title, the description and the image, with "Open in browser" and "×". For a video or
/// music link `playLabel` puts a play button on the image. All texts are plain and untrusted.
/// `cardLabel` is what VoiceOver reads for the card, which opens the link like a tap on it.
struct MumcordLinkCard: View {
    let site: String
    let title: String?
    let description: String?
    let image: UIImage?
    var by: String?
    var playLabel: String?
    let openLabel: String
    /// "Open ‹title› in browser", what VoiceOver reads for the button.
    let openSpokenLabel: String
    let dismissLabel: String
    let cardLabel: String
    let onOpen: () -> Void
    let onDismiss: () -> Void
    var onPlay: (() -> Void)?
    @Environment(\.mumcordTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    /// Widest a card gets, as the desktop's `.link-preview`.
    private static let maxWidth: CGFloat = 400

    var body: some View {
        let colors = theme.colors
        VStack(alignment: .leading, spacing: 0) {
            if let image {
                ZStack {
                    Button(action: onOpen) {
                        Color.clear
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .overlay(Image(uiImage: image).resizable().scaledToFill())
                            .clipped()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    if let playLabel {
                        Button(action: onPlay ?? onOpen) {
                            MumcordIcon(icon: MumcordIcons.play, label: nil, tint: colors.mediaText, size: MumcordSize.iconMd)
                                .frame(width: MumcordSize.touchTargetIos, height: MumcordSize.touchTargetIos)
                                .background(colors.mediaScrim, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playLabel)
                    }
                }
            }
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    LineText(site, style: .caption, color: colors.textMuted)
                    if let title {
                        Text(title)
                            .font(Font(MumcordFonts.font(.bodyStrong, scale: scale)))
                            .foregroundStyle(colors.accentText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if let by {
                        LineText(by, style: .small, color: colors.textSecondary)
                    }
                    if let description {
                        Text(description)
                            .font(Font(MumcordFonts.font(.small, scale: scale)))
                            .foregroundStyle(colors.textSecondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MumcordSpace.s3)
                .padding(.vertical, MumcordSpace.s2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cardLabel)
            .accessibilityAddTraits(.isLink)
            HStack(spacing: MumcordSpace.s1) {
                if let playLabel, image == nil {
                    MumcordButton(text: playLabel, style: .secondary, small: true, action: onPlay ?? onOpen)
                }
                MumcordButton(text: openLabel, style: .ghost, small: true, action: onOpen)
                    .accessibilityLabel(openSpokenLabel)
                Spacer(minLength: 0)
                MumcordIconButton(icon: MumcordIcons.x, label: dismissLabel, iconSize: MumcordSize.iconSm, action: onDismiss)
            }
            .padding(.horizontal, MumcordSpace.s1)
            .padding(.bottom, MumcordSpace.s1)
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .background(colors.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: MumcordRadius.md))
        .overlay(RoundedRectangle(cornerRadius: MumcordRadius.md).stroke(colors.border, lineWidth: 1))
        .padding(.top, MumcordSpace.s2)
    }
}
