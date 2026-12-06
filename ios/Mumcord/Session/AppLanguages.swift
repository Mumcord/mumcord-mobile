// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The languages of the app (FR-5.82): the 37 of the desktop app under the codes the shared
/// `language` setting stores. They are ISO 639-1 codes, but for Klingon, which has none (`tlh`),
/// and Traditional Chinese, which is written differently in Hong Kong and in Taiwan (`zh-HK`,
/// `zh-TW`). `scripts/translations.py` writes their texts into `Resources/<language>.lproj` with
/// the same list; the folders of the written Chinese have iOS's names (`zh-Hans`, `zh-Hant`,
/// `zh-HK`).
let appLanguages: [String] = [
    "en", "bg", "bs", "cs", "da", "de", "el", "es", "et", "fi", "fr", "ga", "hi",
    "hr", "hu", "is", "it", "ja", "ko", "lt", "lv", "mt", "nb", "nl", "pl", "pt",
    "ro", "sk", "sl", "sr", "sv", "tlh", "tr", "uk", "zh", "zh-HK", "zh-TW",
]

/// The names the phone cannot give: it has none for Klingon, and it calls the three written
/// Chinese alike. They are the desktop's names.
private let ownEndonyms: [String: String] = [
    "tlh": "tlhIngan Hol",
    "zh": "简体中文",
    "zh-HK": "繁體中文（香港）",
    "zh-TW": "繁體中文（台灣）",
]

/// A language under its own name ("Deutsch", "Français"), as the desktop's language picker shows it.
func languageEndonym(_ code: String) -> String {
    if let own = ownEndonyms[code] { return own }
    let locale = Locale(identifier: code)
    let name = locale.localizedString(forLanguageCode: code) ?? code
    return name.prefix(1).uppercased(with: locale) + name.dropFirst()
}

/// The app's language for a language of the system settings ("pt-BR", "zh-Hant-MO"), or nil when
/// the app has no texts for it. Chinese follows the desktop: Simplified unless the script or the
/// region says Traditional, where Hong Kong and Macau read their own texts and everyone else
/// Taiwan's.
func appLanguage(of systemLanguage: String) -> String? {
    guard let code = Locale(identifier: systemLanguage).language.languageCode?.identifier else { return nil }
    guard code == "zh" else { return appLanguages.contains(code) ? code : nil }
    let subtags = Set(systemLanguage.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init))
    if subtags.contains("hans") { return "zh" }
    if subtags.contains("hk") || subtags.contains("mo") { return "zh-HK" }
    if subtags.contains("tw") || subtags.contains("hant") { return "zh-TW" }
    return "zh"
}

/// The app's own language in the system settings (iOS → Settings → Mumcord → Language). iOS has
/// no way for an app to switch its own language: the user picks it there, and iOS restarts the
/// app in it. It says the same as the shared `language` setting: nil follows the phone,
/// otherwise one of `appLanguages`.
struct AppLanguages: Sendable {
    /// The languages saved for this app alone, most wanted first; nil when it follows the phone.
    let appPreferences: @Sendable () -> [String]?

    /// The app's own language, or nil when it follows the phone.
    func current() -> String? {
        guard let first = appPreferences()?.first else { return nil }
        // A language the app has no texts for counts as following the phone, as on Android.
        return appLanguage(of: first)
    }

    /// The system's per-app language: iOS saves it as `AppleLanguages` in the app's own
    /// preferences. The launch argument `-AppleLanguages` of the tests is not saved there, so a
    /// test launch follows the phone.
    static let system = AppLanguages {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"] as? [String]
    }

    /// The app follows the phone's language (the tests).
    static let phoneOnly = AppLanguages { nil }
}
