// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.design.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import app.mumcord.mobile.design.R
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme

/** Strength of the accent behind the "Bot" pill, as the desktop's `.bot-badge` (22 %). */
private const val BOT_BADGE_ALPHA = 0.22f

/**
 * The "Bot" pill next to a bot's name (`.bot-badge`, desktop issue #458): a small robot and the
 * word in capitals on a light accent, readable on dark and light. TalkBack reads [label] once,
 * merged with the name of the row it stands in.
 */
@Composable
fun MumcordBotBadge(label: String, modifier: Modifier = Modifier) {
    val colors = MumcordTheme.colors
    Row(
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .background(colors.accent.copy(alpha = BOT_BADGE_ALPHA), CircleShape)
            .padding(horizontal = 5.dp)
            .clearAndSetSemantics { contentDescription = label },
    ) {
        MumcordIcon(MumcordIcons.Bot, contentDescription = null, tint = colors.text, size = 11.dp)
        LineText(
            text = label.uppercase(),
            style = MumcordTheme.typography.caption.copy(
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold,
                letterSpacing = 0.04.em,
            ),
            color = colors.text,
        )
    }
}

/**
 * The Mumcord badge next to the name of someone who uses Mumcord (`.mumcord-badge`, FR-1.61,
 * FR-5.138): the app icon in miniature on its violet tile, the same on dark and light. A phone
 * has no tooltip, so TalkBack reads [label] ("Uses Mumcord") with the name.
 */
@Composable
fun MumcordUsesMumcordBadge(label: String, modifier: Modifier = Modifier) {
    Image(
        painter = painterResource(R.drawable.mumcord_badge),
        contentDescription = null,
        modifier = modifier
            .size(13.dp)
            .clearAndSetSemantics { contentDescription = label },
    )
}
