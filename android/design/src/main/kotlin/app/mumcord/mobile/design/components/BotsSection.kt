// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.design.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordRadius
import app.mumcord.mobile.design.tokens.MumcordSize
import app.mumcord.mobile.design.tokens.MumcordSpace

/**
 * Head of "Bots on this server (N)" below the channel tree (desktop `.bots-section`): a
 * section title that folds the list. [expanded] null shows no chevron (a search decides);
 * [toggleLabel] is what TalkBack names the tap, such as "Expand".
 */
@Composable
fun MumcordBotsHeader(
    title: String,
    expanded: Boolean?,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
    toggleLabel: String? = null,
) {
    val colors = MumcordTheme.colors
    val toggle = if (expanded == null) Modifier else Modifier.clickable(role = Role.Button, onClickLabel = toggleLabel, onClick = onToggle)
    Row(
        horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2),
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .fillMaxWidth()
            .padding(top = MumcordSpace.s3)
            .defaultMinSize(minHeight = MumcordSize.touchTargetAndroid)
            .clip(RoundedCornerShape(MumcordRadius.md))
            .then(toggle)
            .semantics(mergeDescendants = true) { heading() }
            .padding(horizontal = 6.dp),
    ) {
        if (expanded != null) {
            MumcordIcon(
                icon = MumcordIcons.ChevronDown,
                contentDescription = null,
                tint = colors.textMuted,
                size = 20.dp,
                modifier = Modifier.rotate(if (expanded) 0f else -90f),
            )
        }
        LineText(title.uppercase(), MumcordTheme.typography.section, colors.textMuted, Modifier.weight(1f))
    }
}

/**
 * A bot under "Bots on this server" (`.bot-row`): avatar, name with the "Bot" pill, and below
 * it [what], the line with its channel and what it does. TalkBack reads it as one item.
 */
@Composable
fun MumcordBotRow(
    name: String,
    initials: String,
    colorSlot: Int,
    badgeLabel: String,
    what: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    talking: Boolean = false,
) {
    val colors = MumcordTheme.colors
    Row(
        horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3),
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .fillMaxWidth()
            .defaultMinSize(minHeight = MumcordSize.touchTargetAndroid)
            .clip(RoundedCornerShape(MumcordRadius.md))
            .clickable(onClick = onClick)
            .semantics(mergeDescendants = true) {}
            .padding(start = 6.dp, end = MumcordSpace.s2, top = MumcordSpace.s1, bottom = MumcordSpace.s1),
    ) {
        MumcordAvatar(initials, colorSlot, talking = talking)
        Column(Modifier.weight(1f)) {
            Row(
                horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                LineText(name, MumcordTheme.typography.body, colors.textSecondary, Modifier.weight(1f, fill = false))
                MumcordBotBadge(badgeLabel)
            }
            if (what.isNotEmpty()) LineText(what, MumcordTheme.typography.caption, colors.textMuted)
        }
    }
}
