// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.EmojiCatalog
import app.mumcord.mobile.bridge.EmojiInfo
import app.mumcord.mobile.bridge.Reaction

// Reactions and the emoji picker (mobile spec FR-5.122, FR-5.123; the rules are the desktop's,
// Mumcord spec 27). The engine applies an own reaction at once, merges quick taps and checks
// the limits again; the app only offers what is allowed.

/** Different emoji one message can carry (FR-27.43). */
const val MAX_REACTION_EMOJI = 20

/** Different emoji the user can put on one message (FR-27.44). */
const val MAX_OWN_REACTIONS = 10

/** Chips shown before "+N" (FR-27.45). */
const val VISIBLE_CHIPS = 10

/** The hand that shows the skin tones (U+270B raised hand): none, then tone 1 … 5. */
val SKIN_TONE_SWATCHES = listOf("✋", "✋🏻", "✋🏼", "✋🏽", "✋🏾", "✋🏿")

/** Why an emoji cannot be added to a message now. */
enum class ReactionBlock { MessageFull, PersonFull }

/**
 * Why the user cannot react with [emoji] to a message with [reactions], or null when they can.
 * Taking an own reaction back is always possible.
 */
fun reactionBlock(reactions: List<Reaction>, emoji: String): ReactionBlock? {
    val chip = reactions.firstOrNull { it.emoji == emoji }
    if (chip?.own == true) return null
    if (chip == null && reactions.size >= MAX_REACTION_EMOJI) return ReactionBlock.MessageFull
    if (reactions.count { it.own } >= MAX_OWN_REACTIONS) return ReactionBlock.PersonFull
    return null
}

/** The emoji with skin tone [tone] (0 none, 1 … 5), where it has one (FR-27.11). */
fun EmojiInfo.toned(tone: Int): String = tones.getOrNull(tone - 1) ?: emoji

/** Whether the user's own reaction with [emoji] is on [message]. */
fun ChatMessage.reactedWith(emoji: String): Boolean = reactions.any { it.emoji == emoji && it.own }

/** The emoji picker over the chat: for a reaction to [messageId], with a search when [query] is not blank. */
data class EmojiPickerLocal(
    val messageId: String,
    val query: String = "",
    /** The search results of [query]; null while there is no search or it is on its way. */
    val results: List<EmojiInfo>? = null,
)

/** What the picker and the quick row know about emoji; read when they first open. */
data class EmojiLocal(
    /** Every emoji by category, in [language]; null until it was read. */
    val catalog: EmojiCatalog? = null,
    val language: String = "",
    /** The six emoji of the quick row. */
    val quick: List<EmojiInfo> = emptyList(),
    /** "Recently used", most recent first. */
    val recent: List<EmojiInfo> = emptyList(),
    /** The names of skin tone 1 … 5. */
    val toneNames: List<String> = emptyList(),
    /** Names of the emoji in reaction chips, for screen readers. */
    val names: Map<String, String> = emptyMap(),
)

/** The chips of the message [messageId] changed; the message stays where it is. */
fun ChatLocal.reactionsChanged(messageId: String, reactions: List<Reaction>): ChatLocal =
    if (messages.none { it.id == messageId }) {
        this
    } else {
        copy(messages = messages.map { if (it.id == messageId) it.copy(reactions = reactions) else it })
    }

/** A chip under a message, as it is drawn. */
data class ReactionChip(
    val emoji: String,
    val count: Int,
    val own: Boolean,
    /** The emoji's name in the app's language ("thumbs up"); the emoji itself until it is known. */
    val name: String,
)

/**
 * The chips under a message. [hidden] chips follow behind "+N" unless [expanded]; [canChange]
 * is false while the server is not connected or the message cannot get reactions, then the
 * chips only show.
 */
data class ReactionRow(
    val chips: List<ReactionChip>,
    val hidden: Int,
    val expanded: Boolean,
    val canChange: Boolean,
)

/** The chips of [message] as they are drawn, or null when it has none. */
fun reactionRow(message: ChatMessage, names: Map<String, String>, expanded: Boolean, connected: Boolean): ReactionRow? {
    // A deleted message shows its placeholder only (FR-27.48).
    if (message.reactions.isEmpty() || message.deleted) return null
    val all = message.reactions.map { ReactionChip(it.emoji, it.count.toInt(), it.own, names[it.emoji] ?: it.emoji) }
    val hidden = (all.size - VISIBLE_CHIPS).coerceAtLeast(0)
    return ReactionRow(
        chips = if (expanded || hidden == 0) all else all.take(VISIBLE_CHIPS),
        hidden = hidden,
        expanded = expanded,
        canChange = connected && message.canReact,
    )
}
