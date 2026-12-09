// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.EmojiCatalog
import app.mumcord.mobile.bridge.emojiCatalog
import app.mumcord.mobile.bridge.emojiName
import app.mumcord.mobile.bridge.emojiToneNames
import java.util.Locale

/**
 * The emoji the picker offers, with names in the app's language (Mumcord spec 27). The data is
 * the desktop's and lives in the bridge; the tests hand in their own small set.
 */
interface EmojiData {
    /** Every emoji by category. Large: read it off the main thread. */
    fun catalog(language: String): EmojiCatalog

    /** The name of one emoji, its skin tone after a colon ("thumbs up: medium skin tone"). */
    fun name(emoji: String, language: String): String

    /** The names of skin tone 1 … 5 ("light skin tone"). */
    fun toneNames(language: String): List<String>

    companion object {
        /** The data in the bridge. */
        val Bridge: EmojiData = object : EmojiData {
            override fun catalog(language: String) = emojiCatalog(language)
            override fun name(emoji: String, language: String) = emojiName(emoji, language)
            override fun toneNames(language: String) = emojiToneNames(language)
        }
    }
}

/** The desktop code of the language the app shows right now, for the emoji names. */
fun currentEmojiLanguage(): String = appLanguageOf(Locale.getDefault()) ?: "en"
