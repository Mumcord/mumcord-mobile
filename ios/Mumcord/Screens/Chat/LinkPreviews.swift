// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

/// The preview card of `link` under `message` (FR-5.139, FR-5.140), once the engine has it;
/// nothing while it loads or when there is none. Opening and playing go through the link check
/// of the chat, as a tap on the link itself does: nothing of a video or music service is loaded
/// in the app, play opens the service's page or app.
struct LinkPreviewCard: View {
    let link: SafeLink
    let message: ChatMessage
    let actions: ChatController
    let loader: ChatImageLoader
    @State private var loaded: LoadedPreview?
    @Environment(\.displayScale) private var displayScale

    /// The width the card's picture is decoded for; the card is at most 400 pt wide.
    private static let imageWidth: CGFloat = 400

    var body: some View {
        Group {
            if let loaded {
                card(loaded)
            }
        }
        .task(id: link.url) {
            loaded = await loader.preview(link.url, maxPixelSize: Int(Self.imageWidth * displayScale))
        }
    }

    private func card(_ loaded: LoadedPreview) -> some View {
        let preview = loaded.preview
        let player = preview.player
        let site = player?.service ?? preview.siteName ?? preview.host
        let named = preview.title ?? site
        return MumcordLinkCard(
            site: site,
            title: preview.title,
            description: preview.description,
            image: loaded.image,
            by: player?.by,
            playLabel: player?.playable == true ? Strings.chatPreviewPlay(named) : nil,
            openLabel: Strings.chatPreviewOpen,
            openSpokenLabel: Strings.chatPreviewOpenLabel(named),
            dismissLabel: Strings.chatPreviewDismiss,
            cardLabel: Strings.chatPreviewCard(named),
            onOpen: { actions.tapLink(link) },
            onDismiss: { actions.dismissPreview(message, url: link.url) }
        )
        .accessibilityIdentifier("link-preview")
    }
}
