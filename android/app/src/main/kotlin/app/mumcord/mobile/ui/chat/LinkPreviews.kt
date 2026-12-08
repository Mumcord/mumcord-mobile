// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.design.components.MumcordLinkCard

const val LINK_PREVIEW_TEST_TAG = "link-preview"

/** The width the card's picture is decoded for; the card is at most 400 dp wide. */
private val PREVIEW_IMAGE_WIDTH = 400.dp

/**
 * The preview card of [link] under [message] (FR-5.139, FR-5.140), once the engine has it;
 * nothing while it loads or when there is none. Opening and playing go through the link check
 * of the chat, as a tap on the link itself does: nothing of a video or music service is loaded
 * in the app, play opens the service's page or app.
 */
@Composable
fun LinkPreviewCard(link: SafeLink, message: ChatMessage, actions: ChatController, loader: ChatImageLoader) {
    val widthPx = with(LocalDensity.current) { PREVIEW_IMAGE_WIDTH.roundToPx() }
    val loaded by produceState<LoadedPreview?>(null, link.url, loader) { value = loader.preview(link.url, widthPx) }
    val card = loaded ?: return
    val preview = card.preview
    val player = preview.player
    val site = player?.service ?: preview.siteName ?: preview.host
    val named = preview.title ?: site
    MumcordLinkCard(
        site = site,
        title = preview.title,
        description = preview.description,
        image = card.image,
        by = player?.by,
        openLabel = stringResource(R.string.chat_preview_open),
        openSpokenLabel = stringResource(R.string.chat_preview_open_label, named),
        dismissLabel = stringResource(R.string.chat_preview_dismiss),
        cardLabel = stringResource(R.string.chat_preview_card, named),
        playLabel = if (player?.playable == true) stringResource(R.string.chat_preview_play, named) else null,
        onOpen = { actions.tapLink(link) },
        onDismiss = { actions.dismissPreview(message, link.url) },
        modifier = Modifier.testTag(LINK_PREVIEW_TEST_TAG),
    )
}
