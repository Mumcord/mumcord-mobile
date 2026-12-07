// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.design.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordRadius
import app.mumcord.mobile.design.tokens.MumcordSize
import app.mumcord.mobile.design.tokens.MumcordSpace

/** Widest a preview card gets, as the desktop's `.link-preview`. */
private val CARD_MAX_WIDTH = 400.dp

/**
 * A link preview card under a message (desktop `.link-preview`, FR-5.139, FR-5.140): the site,
 * the title, the description and the image, with "Open in browser" and "×". For a video or music
 * link [playLabel] puts a play button on the image. All texts are plain and untrusted.
 *
 * [cardLabel] is what TalkBack reads for the card, which opens the link like a tap on it;
 * [openSpokenLabel] names the page for the "Open in browser" button.
 */
@Composable
fun MumcordLinkCard(
    site: String,
    title: String?,
    description: String?,
    image: ImageBitmap?,
    openLabel: String,
    openSpokenLabel: String,
    dismissLabel: String,
    cardLabel: String,
    onOpen: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    by: String? = null,
    playLabel: String? = null,
    onPlay: () -> Unit = onOpen,
) {
    val colors = MumcordTheme.colors
    Column(
        modifier = modifier
            .padding(top = MumcordSpace.s2)
            .widthIn(max = CARD_MAX_WIDTH)
            .fillMaxWidth()
            .clip(RoundedCornerShape(MumcordRadius.md))
            .background(colors.bgElevated)
            .border(1.dp, colors.border, RoundedCornerShape(MumcordRadius.md)),
    ) {
        if (image != null) {
            Box(contentAlignment = Alignment.Center) {
                // The picture repeats the card; TalkBack reaches the link through the texts.
                Image(
                    bitmap = image,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .fillMaxWidth()
                        .aspectRatio(16f / 9f)
                        .clearAndSetSemantics { }
                        .clickable(onClick = onOpen),
                )
                if (playLabel != null) PlayButton(playLabel, onPlay)
            }
        }
        Column(
            verticalArrangement = Arrangement.spacedBy(2.dp),
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpen)
                .clearAndSetSemantics {
                    contentDescription = cardLabel
                    role = Role.Button
                    onClick(label = openSpokenLabel) {
                        onOpen()
                        true
                    }
                }
                .padding(horizontal = MumcordSpace.s3, vertical = MumcordSpace.s2),
        ) {
            LineText(site, MumcordTheme.typography.caption, colors.textMuted)
            if (title != null) {
                BasicText(
                    text = title,
                    style = MumcordTheme.typography.bodyStrong.copy(color = colors.accentText),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (by != null) LineText(by, MumcordTheme.typography.small, colors.textSecondary)
            if (description != null) {
                BasicText(
                    text = description,
                    style = MumcordTheme.typography.small.copy(color = colors.textSecondary),
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Row(
            horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth().padding(start = MumcordSpace.s1, end = MumcordSpace.s1, bottom = MumcordSpace.s1),
        ) {
            if (playLabel != null && image == null) {
                MumcordButton(text = playLabel, onClick = onPlay, style = MumcordButtonStyle.Secondary, small = true)
            }
            MumcordButton(
                text = openLabel,
                onClick = onOpen,
                style = MumcordButtonStyle.Ghost,
                small = true,
                modifier = Modifier.semantics { contentDescription = openSpokenLabel },
            )
            Spacer(Modifier.weight(1f))
            MumcordIconButton(MumcordIcons.X, dismissLabel, onDismiss, iconSize = MumcordSize.iconSm)
        }
    }
}

/** The round play button on a video or music card's picture. */
@Composable
private fun PlayButton(label: String, onClick: () -> Unit) {
    val colors = MumcordTheme.colors
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(MumcordSize.touchTargetAndroid)
            .clip(CircleShape)
            .background(colors.mediaScrim)
            .clickable(role = Role.Button, onClickLabel = label, onClick = onClick)
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Button
                onClick(label = label) {
                    onClick()
                    true
                }
            },
    ) {
        MumcordIcon(MumcordIcons.Play, contentDescription = null, tint = colors.mediaText, size = MumcordSize.iconMd)
    }
}
