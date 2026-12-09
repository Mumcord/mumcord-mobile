// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.EmojiCatalog
import app.mumcord.mobile.bridge.EmojiCategory
import app.mumcord.mobile.bridge.EmojiInfo
import app.mumcord.mobile.bridge.EmojiSection

private val TONES = listOf("🏻", "🏼", "🏽", "🏾", "🏿")

private fun emoji(seq: String, name: String, code: String, category: EmojiCategory, toned: Boolean = false) =
    EmojiInfo(seq, if (toned) TONES.map { seq + it } else emptyList(), name, code, category)

/** A few emoji of the desktop's list, the quick row's defaults first. */
val FAKE_EMOJI: List<EmojiInfo> = listOf(
    emoji("👍", "thumbs up", "thumbs_up", EmojiCategory.PEOPLE, toned = true),
    emoji("❤️", "red heart", "red_heart", EmojiCategory.SMILEYS),
    emoji("😂", "face with tears of joy", "face_with_tears_of_joy", EmojiCategory.SMILEYS),
    emoji("😮", "face with open mouth", "face_with_open_mouth", EmojiCategory.SMILEYS),
    emoji("😢", "crying face", "crying_face", EmojiCategory.SMILEYS),
    emoji("🎉", "party popper", "party_popper", EmojiCategory.ACTIVITIES),
    emoji("😀", "grinning face", "grinning_face", EmojiCategory.SMILEYS),
    emoji("😃", "grinning face with big eyes", "grinning_face_with_big_eyes", EmojiCategory.SMILEYS),
    emoji("👋", "waving hand", "waving_hand", EmojiCategory.PEOPLE, toned = true),
    emoji("🙏", "folded hands", "folded_hands", EmojiCategory.PEOPLE, toned = true),
    emoji("🐶", "dog face", "dog_face", EmojiCategory.ANIMALS),
    emoji("🍕", "pizza", "pizza", EmojiCategory.FOOD),
    emoji("🚀", "rocket", "rocket", EmojiCategory.TRAVEL),
    emoji("💡", "light bulb", "light_bulb", EmojiCategory.OBJECTS),
    emoji("✅", "check mark button", "check_mark_button", EmojiCategory.SYMBOLS),
    emoji("🏁", "chequered flag", "chequered_flag", EmojiCategory.FLAGS),
)

/** The emoji data of the tests and screenshots, without the bridge. */
object FakeEmojiData : EmojiData {
    override fun catalog(language: String): EmojiCatalog = EmojiCatalog(
        EmojiCategory.entries.mapNotNull { category ->
            FAKE_EMOJI.filter { it.category == category }.takeIf { it.isNotEmpty() }?.let { EmojiSection(category, it) }
        },
    )

    override fun name(emoji: String, language: String): String {
        val base = FAKE_EMOJI.firstOrNull { emoji == it.emoji || emoji in it.tones } ?: return emoji
        val tone = base.tones.indexOf(emoji)
        return if (tone < 0) base.name else "${base.name}: ${toneNames(language)[tone]}"
    }

    override fun toneNames(language: String): List<String> =
        listOf("light skin tone", "medium-light skin tone", "medium skin tone", "medium-dark skin tone", "dark skin tone")
}
