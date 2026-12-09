// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.mumcord.mobile.R
import app.mumcord.mobile.bridge.EmojiCategory
import app.mumcord.mobile.bridge.EmojiInfo
import app.mumcord.mobile.design.components.MumcordIcon
import app.mumcord.mobile.design.components.MumcordTextField
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordSize
import app.mumcord.mobile.design.tokens.MumcordSpace
import app.mumcord.mobile.ui.common.SheetOverlay
import kotlinx.coroutines.launch

const val REACTION_CHIP_TEST_TAG = "reaction-chip"
const val REACTION_ADD_CHIP_TEST_TAG = "reaction-add-chip"
const val REACTION_MORE_CHIPS_TEST_TAG = "reaction-more-chips"
const val QUICK_REACTION_TEST_TAG = "quick-reaction"
const val QUICK_REACTION_MORE_TEST_TAG = "quick-reaction-more"
const val MESSAGE_ACTION_VIEW_REACTIONS_TEST_TAG = "message-action-view-reactions"
const val EMOJI_PICKER_TEST_TAG = "emoji-picker"
const val EMOJI_PICKER_SEARCH_TEST_TAG = "emoji-picker-search"
const val EMOJI_PICKER_ITEM_TEST_TAG = "emoji-picker-item"
const val EMOJI_SKIN_TONE_TEST_TAG = "emoji-skin-tone"
const val REACTIONS_SHEET_TEST_TAG = "reactions-sheet"

private val CHIP_HEIGHT = 30.dp
private val QUICK_SIZE = 48.dp
private val GRID_CELL = 48.dp

// The chip is drawn smaller than it reacts to: the touch area is the minimum size of a target.
private val CHIP_TOUCH = 48.dp
private val GRID_HEIGHT = 320.dp
private val EMOJI_TEXT = 22.sp
private val QUICK_TEXT = 26.sp
private const val DISABLED_ALPHA = 0.38f
private const val OWN_TINT = 0.18f

/**
 * The chips under a message (FR-5.122): emoji and count, tinted where the user reacted. A tap
 * adds or takes back the own reaction, holding a chip lists who reacted. More than ten chips
 * fold behind "+N"; the "+" chip opens the picker. While the server is not connected the chips
 * only show.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ReactionChips(messageId: String, row: ReactionRow, actions: ChatController) {
    val viewLabel = stringResource(R.string.reactions_view)
    val notConnected = stringResource(R.string.reactions_not_connected)
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
        modifier = Modifier.semantics { if (!row.canChange) stateDescription = notConnected },
    ) {
        for (chip in row.chips) {
            val label = chipLabel(chip)
            val clickLabel = stringResource(if (chip.own) R.string.reactions_remove_own else R.string.reactions_add_own)
            Chip(
                own = chip.own,
                enabled = row.canChange,
                onClick = { actions.react(messageId, chip.emoji) },
                onLongClick = { actions.openReactions(messageId) },
                clickLabel = clickLabel,
                modifier = Modifier.testTag(REACTION_CHIP_TEST_TAG).semantics {
                    contentDescription = label
                    customActions = listOf(
                        CustomAccessibilityAction(viewLabel) {
                            actions.openReactions(messageId)
                            true
                        },
                    )
                },
            ) {
                BasicText(chip.emoji, style = MumcordTheme.typography.body)
                BasicText(chip.count.toString(), style = MumcordTheme.typography.smallStrong.copy(color = chipTextColor(chip.own)))
            }
        }
        if (row.hidden > 0) {
            val text = if (row.expanded) stringResource(R.string.reactions_show_fewer) else "+${row.hidden}"
            val label = if (row.expanded) text else stringResource(R.string.reactions_show_more, row.hidden)
            Chip(
                own = false,
                enabled = true,
                onClick = { actions.toggleChips(messageId) },
                clickLabel = label,
                modifier = Modifier.testTag(REACTION_MORE_CHIPS_TEST_TAG).semantics { contentDescription = label },
            ) {
                BasicText(text, style = MumcordTheme.typography.smallStrong.copy(color = MumcordTheme.colors.textSecondary))
            }
        }
        if (row.canChange) {
            val label = stringResource(R.string.reactions_react)
            Chip(
                own = false,
                enabled = true,
                onClick = { actions.openPicker(messageId) },
                clickLabel = label,
                modifier = Modifier.testTag(REACTION_ADD_CHIP_TEST_TAG).semantics { contentDescription = label },
            ) {
                MumcordIcon(MumcordIcons.Plus, contentDescription = null, tint = MumcordTheme.colors.textSecondary, size = MumcordSize.iconSm)
            }
        }
    }
}

/** "Thumbs up, 3 reactions, including you". */
@Composable
private fun chipLabel(chip: ReactionChip): String =
    pluralStringResource(
        if (chip.own) R.plurals.reactions_chip_own else R.plurals.reactions_chip,
        chip.count,
        chip.name,
        chip.count,
    )

@Composable
private fun chipTextColor(own: Boolean) = if (own) MumcordTheme.colors.accentText else MumcordTheme.colors.textSecondary

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Chip(
    own: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
    clickLabel: String,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    val colors = MumcordTheme.colors
    val shape = RoundedCornerShape(CHIP_HEIGHT / 2)
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .defaultMinSize(minHeight = CHIP_TOUCH, minWidth = CHIP_TOUCH)
            // Holding a chip lists who reacted, also while the chip cannot be tapped.
            .combinedClickable(
                interactionSource = null,
                indication = null,
                enabled = enabled || onLongClick != null,
                onClickLabel = clickLabel,
                role = Role.Button,
                onClick = { if (enabled) onClick() },
                onLongClick = onLongClick,
            )
            .then(if (enabled) Modifier else Modifier.semantics { disabled() }),
    ) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier
                .defaultMinSize(minHeight = CHIP_HEIGHT, minWidth = CHIP_HEIGHT)
                .clip(shape)
                .background(if (own) colors.accent.copy(alpha = OWN_TINT) else colors.bgElevated)
                .border(1.dp, if (own) colors.accent else colors.border, shape)
                .padding(horizontal = MumcordSpace.s2),
        ) {
            content()
        }
    }
}

/**
 * The quick row at the top of the message actions (FR-27.24): the six most-used emoji with the
 * skin tone, tinted where the user reacted, and "More reactions" for the picker.
 */
@Composable
fun QuickReactionRow(messageId: String, quick: List<QuickEmoji>, actions: ChatController) {
    val colors = MumcordTheme.colors
    val quickLabel = stringResource(R.string.reactions_quick_row)
    Row(
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(horizontal = MumcordSpace.s1).semantics { contentDescription = quickLabel },
    ) {
        for (emoji in quick) {
            val blockedWords = emoji.blocked?.let { blockText(it) }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(QUICK_SIZE)
                    .clip(CircleShape)
                    .background(if (emoji.own) colors.accent.copy(alpha = OWN_TINT) else colors.bgElevated)
                    .clickable(onClick = { actions.react(messageId, emoji.emoji) })
                    .alpha(if (emoji.blocked != null) DISABLED_ALPHA else 1f)
                    .testTag(QUICK_REACTION_TEST_TAG)
                    .semantics {
                        contentDescription = emoji.name
                        role = Role.Button
                        selected = emoji.own
                        if (blockedWords != null) stateDescription = blockedWords
                    },
            ) {
                BasicText(emoji.emoji, style = MumcordTheme.typography.body.copy(fontSize = QUICK_TEXT))
            }
        }
        val moreLabel = stringResource(R.string.reactions_more)
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(QUICK_SIZE)
                .clip(CircleShape)
                .background(colors.bgElevated)
                .clickable(onClick = { actions.openPicker(messageId) })
                .testTag(QUICK_REACTION_MORE_TEST_TAG)
                .semantics {
                    contentDescription = moreLabel
                    role = Role.Button
                },
        ) {
            MumcordIcon(MumcordIcons.Plus, contentDescription = null, tint = colors.textSecondary, size = MumcordSize.iconMd)
        }
    }
}

@Composable
private fun blockText(block: ReactionBlock): String = stringResource(
    when (block) {
        ReactionBlock.MessageFull -> R.string.reactions_message_full
        ReactionBlock.PersonFull -> R.string.reactions_person_full
    },
)

/**
 * The emoji picker for a reaction (FR-5.123): a search in the app's language and English, the
 * categories with "Recently used" first, and the skin tone, which applies everywhere. Picking
 * an emoji reacts and closes the picker.
 */
@Composable
fun EmojiPickerSheet(sheet: ChatSheet.EmojiPicker, actions: ChatController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val sections = pickerSections(sheet)
    SheetOverlay(stringResource(R.string.reactions_react), actions::dismissSheet, topInsets, bottomInsets) {
        MumcordTextField(
            value = sheet.query,
            onValueChange = actions::searchEmoji,
            label = stringResource(R.string.emoji_search),
            placeholder = stringResource(R.string.emoji_search),
            trailingIcon = MumcordIcons.Search,
            modifier = Modifier.testTag(EMOJI_PICKER_SEARCH_TEST_TAG),
        )
        if (sheet.results == null && sheet.query.isBlank()) {
            // The category tabs: a tap scrolls the grid to its category.
            Row(
                horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
                modifier = Modifier.horizontalScroll(rememberScrollState()),
            ) {
                for (section in sections) {
                    val title = section.title
                    Box(
                        contentAlignment = Alignment.Center,
                        modifier = Modifier
                            .size(QUICK_SIZE)
                            .clip(CircleShape)
                            .clickable(onClick = { scope.launch { gridState.scrollToItem(section.firstIndex) } })
                            .semantics {
                                contentDescription = title
                                role = Role.Tab
                            },
                    ) {
                        BasicText(section.icon, style = MumcordTheme.typography.body.copy(fontSize = EMOJI_TEXT))
                    }
                }
            }
        }
        LazyVerticalGrid(
            columns = GridCells.Adaptive(GRID_CELL),
            state = gridState,
            modifier = Modifier.fillMaxWidth().height(GRID_HEIGHT).testTag(EMOJI_PICKER_TEST_TAG),
        ) {
            val results = sheet.results
            when {
                results != null && results.isEmpty() -> header(R.string.emoji_no_results)
                results != null -> {
                    header(R.string.emoji_search_results)
                    emojiItems(results, sheet, actions)
                }
                sheet.query.isNotBlank() -> Unit
                else -> for (section in sections) {
                    item(span = { GridItemSpan(maxLineSpan) }) { GridHeader(section.title) }
                    emojiItems(section.emoji, sheet, actions)
                }
            }
        }
        SkinTones(sheet, actions)
    }
}

/** One section of the picker's grid, with the index of its heading for the tabs. */
private data class PickerSection(val title: String, val icon: String, val emoji: List<EmojiInfo>, val firstIndex: Int)

@Composable
private fun pickerSections(sheet: ChatSheet.EmojiPicker): List<PickerSection> {
    val recentTitle = stringResource(R.string.emoji_category_recent)
    val titles = EmojiCategory.entries.associateWith { categoryTitle(it) }
    val parts = buildList {
        if (sheet.recent.isNotEmpty()) add(Triple(recentTitle, "🕘", sheet.recent))
        sheet.catalog?.sections?.forEach { add(Triple(titles.getValue(it.category), it.emoji.firstOrNull()?.emoji.orEmpty(), it.emoji)) }
    }
    var index = 0
    return parts.map { (title, icon, emoji) ->
        PickerSection(title, icon, emoji, index).also { index += 1 + emoji.size }
    }
}

@Composable
private fun categoryTitle(category: EmojiCategory): String = stringResource(
    when (category) {
        EmojiCategory.SMILEYS -> R.string.emoji_category_smileys
        EmojiCategory.PEOPLE -> R.string.emoji_category_people
        EmojiCategory.ANIMALS -> R.string.emoji_category_animals
        EmojiCategory.FOOD -> R.string.emoji_category_food
        EmojiCategory.ACTIVITIES -> R.string.emoji_category_activities
        EmojiCategory.TRAVEL -> R.string.emoji_category_travel
        EmojiCategory.OBJECTS -> R.string.emoji_category_objects
        EmojiCategory.SYMBOLS -> R.string.emoji_category_symbols
        EmojiCategory.FLAGS -> R.string.emoji_category_flags
    },
)

private fun LazyGridScope.header(text: Int) {
    item(span = { GridItemSpan(maxLineSpan) }) { GridHeader(stringResource(text)) }
}

@Composable
private fun GridHeader(title: String) {
    BasicText(
        title,
        style = MumcordTheme.typography.captionStrong.copy(color = MumcordTheme.colors.textMuted),
        modifier = Modifier.padding(top = MumcordSpace.s2, bottom = MumcordSpace.s1).semantics { heading() },
    )
}

private fun LazyGridScope.emojiItems(emoji: List<EmojiInfo>, sheet: ChatSheet.EmojiPicker, actions: ChatController) {
    items(emoji, key = null) { info ->
        val toned = info.toned(sheet.tone)
        val block = reactionBlock(sheet.message.reactions, toned)
        val blockWords = block?.let { blockText(it) }
        val label = emojiLabel(info, sheet.tone, sheet.toneNames)
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(GRID_CELL)
                .clip(CircleShape)
                .then(
                    if (sheet.message.reactedWith(toned)) Modifier.background(MumcordTheme.colors.accent.copy(alpha = OWN_TINT)) else Modifier,
                )
                .clickable(onClick = { actions.react(sheet.message.id, toned) })
                .alpha(if (block != null) DISABLED_ALPHA else 1f)
                .testTag(EMOJI_PICKER_ITEM_TEST_TAG)
                .semantics {
                    contentDescription = label
                    role = Role.Button
                    if (blockWords != null) stateDescription = blockWords
                },
        ) {
            BasicText(toned, style = MumcordTheme.typography.body.copy(fontSize = EMOJI_TEXT))
        }
    }
}

/** The six skin tones; the choice is saved for the whole app (FR-27.11). */
@Composable
private fun SkinTones(sheet: ChatSheet.EmojiPicker, actions: ChatController) {
    val colors = MumcordTheme.colors
    val title = stringResource(R.string.emoji_skin_tone)
    val none = stringResource(R.string.emoji_no_skin_tone)
    Column(verticalArrangement = Arrangement.spacedBy(MumcordSpace.s1)) {
        BasicText(title, style = MumcordTheme.typography.smallStrong.copy(color = colors.textSecondary), modifier = Modifier.clearAndSetSemantics { })
        Row(
            horizontalArrangement = Arrangement.SpaceBetween,
            modifier = Modifier.fillMaxWidth().selectableGroup().semantics { contentDescription = title },
        ) {
            SKIN_TONE_SWATCHES.forEachIndexed { tone, swatch ->
                val selected = sheet.tone == tone
                val name = if (tone == 0) none else sheet.toneNames.getOrNull(tone - 1).orEmpty()
                Box(
                    contentAlignment = Alignment.Center,
                    modifier = Modifier
                        .size(QUICK_SIZE)
                        .clip(CircleShape)
                        .then(if (selected) Modifier.border(2.dp, colors.accent, CircleShape) else Modifier)
                        .selectable(selected = selected, role = Role.RadioButton, onClick = { actions.setSkinTone(tone) })
                        .testTag(EMOJI_SKIN_TONE_TEST_TAG)
                        .semantics { contentDescription = name },
                ) {
                    BasicText(swatch, style = MumcordTheme.typography.body.copy(fontSize = EMOJI_TEXT))
                }
            }
        }
    }
}

/**
 * "View reactions" (FR-5.122): per emoji who reacted, the user first as "You". Names are the
 * server's, shown as plain text. Reactions some history holder reported name that holder.
 */
@Composable
fun ReactionsSheet(sheet: ChatSheet.Reactions, actions: ChatController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    val colors = MumcordTheme.colors
    val you = stringResource(R.string.reactions_you)
    SheetOverlay(stringResource(R.string.reactions_title), actions::dismissSheet, topInsets, bottomInsets) {
        Column(verticalArrangement = Arrangement.spacedBy(MumcordSpace.s3), modifier = Modifier.testTag(REACTIONS_SHEET_TEST_TAG)) {
            for (reaction in sheet.message.reactions) {
                val chip = ReactionChip(reaction.emoji, reaction.count.toInt(), reaction.own, sheet.names[reaction.emoji] ?: reaction.emoji)
                val label = chipLabel(chip)
                val names = reaction.reactors.joinToString(", ") { if (it.own) you else it.name }
                Row(
                    horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3),
                    verticalAlignment = Alignment.Top,
                    modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { contentDescription = "$label. $names" },
                ) {
                    BasicText(reaction.emoji, style = MumcordTheme.typography.body.copy(fontSize = QUICK_TEXT))
                    Column(Modifier.weight(1f)) {
                        BasicText(reaction.count.toString(), style = MumcordTheme.typography.smallStrong.copy(color = colors.textSecondary))
                        BasicText(names, style = MumcordTheme.typography.body.copy(color = colors.text))
                    }
                }
            }
            val reporters = sheet.message.reactions.flatMap { it.reporters }.distinct()
            reporters.firstOrNull()?.let { first ->
                BasicText(
                    if (reporters.size == 1) {
                        stringResource(R.string.reactions_from_history, first)
                    } else {
                        stringResource(R.string.reactions_from_history_many, first)
                    },
                    style = MumcordTheme.typography.caption.copy(color = colors.textMuted),
                )
            }
        }
    }
}
