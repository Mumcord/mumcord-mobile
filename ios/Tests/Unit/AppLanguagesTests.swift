// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

@testable import Mumcord

/// The app's languages and its own language in the system settings (FR-5.82).
final class AppLanguagesTests: XCTestCase {
    func testTheAppShipsTheThirtySevenLanguagesOfTheDesktop() {
        XCTAssertEqual(appLanguages.count, 37)
        // iOS names the written Chinese by script; the other folders have the language's code.
        let folders = appLanguages.map { ["zh": "zh-Hans", "zh-TW": "zh-Hant"][$0] ?? $0 }
        XCTAssertEqual(Set(Bundle.main.localizations.filter { $0 != "Base" }), Set(folders))
    }

    func testTheSystemsLanguageForTheAppIsOneOfTheAppsLanguages() {
        XCTAssertNil(AppLanguages { nil }.current(), "follows the phone")
        XCTAssertNil(AppLanguages { [] }.current())
        XCTAssertEqual(AppLanguages { ["de"] }.current(), "de")
        XCTAssertEqual(AppLanguages { ["pt-BR", "en"] }.current(), "pt", "the language without its region")
        XCTAssertNil(AppLanguages { ["sw"] }.current(), "a language without texts follows the phone, as on Android")
        XCTAssertEqual(AppLanguages { ["tlh"] }.current(), "tlh")
        XCTAssertEqual(AppLanguages { ["sr-Latn-RS"] }.current(), "sr")
    }

    func testChineseIsSimplifiedOrTheTraditionalOfItsRegion() {
        XCTAssertEqual(appLanguage(of: "zh"), "zh")
        XCTAssertEqual(appLanguage(of: "zh-Hans-CN"), "zh")
        XCTAssertEqual(appLanguage(of: "zh-Hans-HK"), "zh")
        XCTAssertEqual(appLanguage(of: "zh-HK"), "zh-HK")
        XCTAssertEqual(appLanguage(of: "zh-Hant-HK"), "zh-HK")
        XCTAssertEqual(appLanguage(of: "zh-Hant-MO"), "zh-HK")
        XCTAssertEqual(appLanguage(of: "zh-TW"), "zh-TW")
        XCTAssertEqual(appLanguage(of: "zh-Hant-TW"), "zh-TW")
        XCTAssertEqual(appLanguage(of: "zh-Hant"), "zh-TW")
        for language in appLanguages {
            XCTAssertEqual(appLanguage(of: language), language)
        }
    }

    func testLanguagesShowUnderTheirOwnNames() {
        XCTAssertEqual(languageEndonym("de"), "Deutsch")
        XCTAssertEqual(languageEndonym("fr"), "Français")
        XCTAssertEqual(languageEndonym("pl"), "Polski")
        // The phone has no name for Klingon and one name for the three written Chinese.
        XCTAssertEqual(languageEndonym("tlh"), "tlhIngan Hol")
        XCTAssertEqual(languageEndonym("zh"), "简体中文")
        XCTAssertEqual(languageEndonym("zh-HK"), "繁體中文（香港）")
        XCTAssertEqual(languageEndonym("zh-TW"), "繁體中文（台灣）")
        XCTAssertEqual(Set(appLanguages.map(languageEndonym)).count, appLanguages.count)
    }
}
