// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import android.app.LocaleManager
import android.content.Context
import android.os.Build
import android.os.LocaleList
import androidx.annotation.RequiresApi
import java.text.Collator
import java.util.Locale

/**
 * The languages of the app (FR-5.82): the 37 of the desktop app under the codes the shared
 * `language` setting stores. They are ISO 639-1 codes, but for Klingon, which has none (`tlh`),
 * and Traditional Chinese, which is written differently in Hong Kong and in Taiwan (`zh-HK`,
 * `zh-TW`). `scripts/translations.py` writes their texts and `res/xml/locales_config.xml` with
 * the same list.
 */
val APP_LANGUAGES: List<String> = listOf(
    "en", "bg", "bs", "cs", "da", "de", "el", "es", "et", "fi", "fr", "ga", "hi",
    "hr", "hu", "is", "it", "ja", "ko", "lt", "lv", "mt", "nb", "nl", "pl", "pt",
    "ro", "sk", "sl", "sr", "sv", "tlh", "tr", "uk", "zh", "zh-HK", "zh-TW",
)

/**
 * The names the phone cannot give: it has none for Klingon, and it calls the three written
 * Chinese alike. They are the desktop's names.
 */
private val OWN_ENDONYMS: Map<String, String> = mapOf(
    "tlh" to "tlhIngan Hol",
    "zh" to "简体中文",
    "zh-HK" to "繁體中文（香港）",
    "zh-TW" to "繁體中文（台灣）",
)

/** A language under its own name ("Deutsch", "Français"), as the desktop's language picker shows it. */
fun languageEndonym(code: String): String {
    OWN_ENDONYMS[code]?.let { return it }
    val locale = Locale.forLanguageTag(code)
    return locale.getDisplayLanguage(locale).replaceFirstChar { it.titlecase(locale) }
}

/**
 * The app's language for a language of the phone ("pt-BR", "zh-Hant-MO"), or null when the app
 * has no texts for it. Chinese follows the desktop: Simplified unless the script or the region
 * says Traditional, where Hong Kong and Macau read their own texts and everyone else Taiwan's.
 */
fun appLanguageOf(locale: Locale): String? {
    if (locale.language != "zh") return locale.language.takeIf { it in APP_LANGUAGES }
    return when {
        locale.script == "Hans" -> "zh"
        locale.country == "HK" || locale.country == "MO" -> "zh-HK"
        locale.country == "TW" || locale.script == "Hant" -> "zh-TW"
        else -> "zh"
    }
}

/** The languages in the order of their own names, as on the desktop. */
fun languagesByEndonym(): List<String> {
    val collator = Collator.getInstance(Locale.ENGLISH)
    return APP_LANGUAGES.sortedWith(compareBy(collator) { languageEndonym(it) })
}

/**
 * The phone's own language setting for this app (Android 13 and later). It says the same as the
 * shared `language` setting: null follows the phone, otherwise one of [APP_LANGUAGES].
 */
interface AppLanguages {
    /** False on Android 12, which has no language per app: there the app follows the phone. */
    val available: Boolean

    /** The app's own language, or null when it follows the phone. */
    fun current(): String?

    /** Switches the app's language; the system then recreates the screens in it. */
    fun set(language: String?)

    companion object {
        /** The app follows the phone's language (Android 12, and the tests). */
        val PhoneOnly: AppLanguages = object : AppLanguages {
            override val available = false

            override fun current(): String? = null

            override fun set(language: String?) = Unit
        }

        fun of(context: Context): AppLanguages =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                SystemAppLanguages(context.getSystemService(LocaleManager::class.java))
            } else {
                PhoneOnly
            }
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private class SystemAppLanguages(private val manager: LocaleManager) : AppLanguages {
    override val available = true

    override fun current(): String? {
        val locales = manager.applicationLocales
        // A language the app has no texts for (set with adb, for example) counts as following the phone.
        return if (locales.isEmpty) null else appLanguageOf(locales[0])
    }

    override fun set(language: String?) {
        manager.applicationLocales = language?.let(LocaleList::forLanguageTags) ?: LocaleList.getEmptyLocaleList()
    }
}
