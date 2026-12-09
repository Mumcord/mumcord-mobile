// SPDX-License-Identifier: AGPL-3.0-only

//! The word matcher of the content filter: whole words only, upper and lower case alike,
//! Unicode-aware.
//!
//! Text is cut into words at the Unicode word boundaries (UAX #29), so a listed word never
//! matches inside a longer word (no "Scunthorpe problem"): "ass" does not touch "class" or
//! "assistant". An entry of several words ("blow job", "s&m") matches the same words with the
//! same punctuation between them, any run of spaces counting as one space. Scripts written
//! without spaces (Chinese, Japanese Hiragana) are cut into single characters by the same rules,
//! so a Chinese entry of two characters matches those two characters in a row.
//!
//! The entries are compiled once into a map from their first word to the entries starting with
//! it, so masking a text costs one lookup per word.

use std::collections::HashMap;

use icu_normalizer::ComposingNormalizerBorrowed;
use icu_properties::CodePointMapData;
use icu_properties::props::GeneralCategory;
use unicode_segmentation::UnicodeSegmentation;

/// The built-in list of a language of the app (desktop codes), from the LDNOOBW lists in
/// `bridge/wordlists/`. `None` for a language without a list.
pub(crate) fn builtin_list(language: &str) -> Option<&'static str> {
    Some(match language {
        "cs" => include_str!("../../wordlists/cs.txt"),
        "da" => include_str!("../../wordlists/da.txt"),
        "de" => include_str!("../../wordlists/de.txt"),
        "en" => include_str!("../../wordlists/en.txt"),
        "es" => include_str!("../../wordlists/es.txt"),
        "fi" => include_str!("../../wordlists/fi.txt"),
        "fr" => include_str!("../../wordlists/fr.txt"),
        "hi" => include_str!("../../wordlists/hi.txt"),
        "hu" => include_str!("../../wordlists/hu.txt"),
        "it" => include_str!("../../wordlists/it.txt"),
        "ja" => include_str!("../../wordlists/ja.txt"),
        "ko" => include_str!("../../wordlists/ko.txt"),
        "nb" => include_str!("../../wordlists/nb.txt"),
        "nl" => include_str!("../../wordlists/nl.txt"),
        "pl" => include_str!("../../wordlists/pl.txt"),
        "pt" => include_str!("../../wordlists/pt.txt"),
        "sv" => include_str!("../../wordlists/sv.txt"),
        "tlh" => include_str!("../../wordlists/tlh.txt"),
        "tr" => include_str!("../../wordlists/tr.txt"),
        // The list is written in simplified characters; most of it is shared with the
        // traditional writing.
        "zh" | "zh-HK" | "zh-TW" => include_str!("../../wordlists/zh.txt"),
        _ => return None,
    })
}

/// The entries of a list file: one per line, `#` starts a comment line.
pub(crate) fn list_entries(list: &str) -> impl Iterator<Item = &str> {
    list.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
}

/// One word of a text: its place and the form it is compared in.
struct Word {
    start: usize,
    end: usize,
    key: String,
}

/// An entry after its first word: the following words, each with the punctuation before it.
struct Entry {
    rest: Vec<(String, String)>,
}

pub(crate) struct Matcher {
    entries: HashMap<String, Vec<Entry>>,
}

impl Matcher {
    /// Compiles the built-in lists and the user's own words. Built-in entries that would hit
    /// ordinary text are left out: a single letter or character (in Chinese a single character
    /// is part of countless harmless words) and entries made of numbers only.
    pub(crate) fn new<'a>(builtin: impl IntoIterator<Item = &'a str>, own: &[String]) -> Self {
        let mut matcher = Self {
            entries: HashMap::new(),
        };
        for list in builtin {
            for entry in list_entries(list) {
                if !too_common(entry) {
                    matcher.add(entry);
                }
            }
        }
        for word in own {
            matcher.add(word);
        }
        for entries in matcher.entries.values_mut() {
            // The longest entry wins: "blow job" before "blow".
            entries.sort_by_key(|entry| std::cmp::Reverse(entry.rest.len()));
        }
        matcher
    }

    fn add(&mut self, entry: &str) {
        let words = words(entry);
        let Some((first, others)) = words.split_first() else {
            return;
        };
        let mut rest = Vec::with_capacity(others.len());
        let mut end = first.end;
        for word in others {
            rest.push((gap_key(&entry[end..word.start]), word.key.clone()));
            end = word.end;
        }
        let entries = self.entries.entry(first.key.clone()).or_default();
        if !entries.iter().any(|known| known.rest == rest) {
            entries.push(Entry { rest });
        }
    }

    /// Nothing to look for.
    pub(crate) fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// `text` with every listed word masked, or `None` when nothing matched.
    pub(crate) fn mask(&self, text: &str) -> Option<String> {
        if self.entries.is_empty() {
            return None;
        }
        let words = words(text);
        let mut hits = Vec::new();
        let mut i = 0;
        while i < words.len() {
            let length = self.entries.get(&words[i].key).and_then(|entries| {
                entries
                    .iter()
                    .find(|entry| entry.matches(text, &words, i))
                    .map(|entry| entry.rest.len() + 1)
            });
            match length {
                Some(length) => {
                    hits.push((words[i].start, words[i + length - 1].end));
                    i += length;
                }
                None => i += 1,
            }
        }
        if hits.is_empty() {
            return None;
        }
        let mut masked = String::with_capacity(text.len());
        let mut done = 0;
        for (start, end) in hits {
            masked.push_str(&text[done..start]);
            mask_into(&mut masked, &text[start..end]);
            done = end;
        }
        masked.push_str(&text[done..]);
        Some(masked)
    }
}

impl Entry {
    fn matches(&self, text: &str, words: &[Word], first: usize) -> bool {
        self.rest.iter().enumerate().all(|(k, (gap, key))| {
            let index = first + 1 + k;
            words.get(index).is_some_and(|word| {
                word.key == *key && gap_key(&text[words[index - 1].end..word.start]) == *gap
            })
        })
    }
}

/// First letter plus an asterisk for every further character (`f***`); spaces inside a phrase
/// stay. A match of a single character becomes one asterisk.
fn mask_into(out: &mut String, matched: &str) {
    let mut graphemes = matched.graphemes(true);
    let Some(first) = graphemes.next() else {
        return;
    };
    let mut rest = graphemes.peekable();
    if rest.peek().is_none() {
        out.push('*');
        return;
    }
    out.push_str(first);
    for grapheme in rest {
        if grapheme.chars().all(char::is_whitespace) {
            out.push_str(grapheme);
        } else {
            out.push('*');
        }
    }
}

pub(crate) fn too_common(entry: &str) -> bool {
    let words = words(entry);
    let numbers_only = words
        .iter()
        .all(|word| word.key.chars().all(char::is_numeric));
    let single_letter = entry.graphemes(true).count() == 1
        && entry.chars().next().is_some_and(char::is_alphanumeric);
    numbers_only || single_letter
}

/// The words of `text` at the Unicode word boundaries: segments with a letter, a digit or a
/// symbol such as an emoji; spaces and punctuation are not words.
fn words(text: &str) -> Vec<Word> {
    text.split_word_bound_indices()
        .filter(|(_, segment)| segment.chars().any(is_word_char))
        .map(|(start, segment)| Word {
            start,
            end: start + segment.len(),
            key: word_key(segment),
        })
        .collect()
}

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric()
        || CodePointMapData::<GeneralCategory>::new().get(c) == GeneralCategory::OtherSymbol
}

/// The form words are compared in: composed (NFC), lower case, and emoji without their skin
/// tone or presentation selector.
fn word_key(word: &str) -> String {
    ComposingNormalizerBorrowed::new_nfc()
        .normalize(word)
        .chars()
        .filter(|c| !matches!(c, '\u{FE0F}' | '\u{1F3FB}'..='\u{1F3FF}'))
        .flat_map(char::to_lowercase)
        .collect()
}

/// The punctuation between two words as it is compared: any run of spaces is one space.
fn gap_key(gap: &str) -> String {
    let mut key = String::with_capacity(gap.len());
    let mut space = false;
    for c in gap.chars() {
        if c.is_whitespace() {
            if !space {
                key.push(' ');
            }
            space = true;
        } else {
            key.extend(c.to_lowercase());
            space = false;
        }
    }
    key
}

#[cfg(test)]
mod tests {
    use super::*;

    fn own(words: &[&str]) -> Matcher {
        let words: Vec<String> = words.iter().map(|w| (*w).to_owned()).collect();
        Matcher::new([], &words)
    }

    fn mask(matcher: &Matcher, text: &str) -> String {
        matcher.mask(text).unwrap_or_else(|| text.to_owned())
    }

    fn english() -> Matcher {
        Matcher::new(builtin_list("en"), &[])
    }

    #[test]
    fn a_listed_word_keeps_its_first_letter() {
        let matcher = english();
        assert_eq!(mask(&matcher, "what the fuck"), "what the f***");
        assert_eq!(mask(&matcher, "Shit, again!"), "S***, again!");
    }

    #[test]
    fn case_does_not_matter() {
        let matcher = english();
        assert_eq!(mask(&matcher, "FUCK Fuck fUcK"), "F*** F*** f***");
    }

    #[test]
    fn words_inside_other_words_stay() {
        // The Scunthorpe problem: listed words inside harmless words.
        let matcher = english();
        for text in [
            "Scunthorpe United",
            "a class assignment for the assistant",
            "Middlesex and Essex",
            "shitake mushrooms",
            "cocktail at the analyst's",
            "the therapist",
            "Penistone station",
            "grape juice",
        ] {
            assert_eq!(matcher.mask(text), None, "{text}");
        }
    }

    #[test]
    fn punctuation_around_a_word_still_counts_as_a_boundary() {
        let matcher = english();
        assert_eq!(
            mask(&matcher, "(fuck) \"shit\" fuck."),
            "(f***) \"s***\" f***."
        );
        assert_eq!(mask(&matcher, "fuck-you"), "f***-you");
    }

    #[test]
    fn phrases_match_with_any_spaces_and_the_same_punctuation() {
        let matcher = english();
        assert_eq!(mask(&matcher, "a blow job"), "a b*** ***");
        assert_eq!(mask(&matcher, "a blow   job"), "a b***   ***");
        assert_eq!(mask(&matcher, "s&m"), "s**");
        assert_eq!(matcher.mask("s m and s-m"), None);
        assert_eq!(matcher.mask("a blow, job"), None);
    }

    #[test]
    fn several_languages_are_combined() {
        let matcher = Matcher::new(
            [builtin_list("de"), builtin_list("en")]
                .into_iter()
                .flatten(),
            &[],
        );
        assert_eq!(mask(&matcher, "Scheiße, fuck"), "S******, f***");
        // German compound words around a listed word stay.
        assert_eq!(matcher.mask("Arschloch"), Some("A********".to_owned()));
        assert_eq!(matcher.mask("Scheißegal"), None);
    }

    #[test]
    fn unicode_letters_and_composed_forms_compare_alike() {
        let matcher = own(&["café", "Ärger"]);
        // "e" plus a combining accent is the same word as "é".
        assert_eq!(mask(&matcher, "cafe\u{301} au lait"), "c*** au lait");
        assert_eq!(mask(&matcher, "ÄRGER und ärger"), "Ä**** und ä****");
        assert_eq!(matcher.mask("Ärgernis"), None);
    }

    #[test]
    fn other_scripts_match_whole_words() {
        let matcher = own(&["дурак", "μαλάκα"]);
        assert_eq!(mask(&matcher, "Ты ДУРАК!"), "Ты Д****!");
        assert_eq!(mask(&matcher, "ρε μαλάκα"), "ρε μ*****");
        assert_eq!(matcher.mask("дураки"), None);
    }

    #[test]
    fn chinese_entries_match_their_characters_but_single_characters_are_left_out() {
        let matcher = Matcher::new(builtin_list("zh"), &[]);
        assert_eq!(mask(&matcher, "你这个下贱的人"), "你这个下*的人");
        // "乳" (milk, breast) is on the list alone; it must not hit "牛乳" (cow's milk).
        assert_eq!(matcher.mask("我喝牛乳"), None);
        // "13." is on the list; numbers stay.
        assert_eq!(matcher.mask("我有13个苹果"), None);
    }

    #[test]
    fn japanese_katakana_words_match_whole() {
        let matcher = Matcher::new(builtin_list("ja"), &[]);
        assert_eq!(mask(&matcher, "アナル"), "ア**");
        assert_eq!(matcher.mask("アナログ"), None);
    }

    #[test]
    fn emoji_match_with_any_skin_tone() {
        let matcher = english();
        assert_eq!(mask(&matcher, "you 🖕🏽"), "you *");
        assert_eq!(mask(&matcher, "🖕"), "*");
    }

    #[test]
    fn own_words_are_masked_and_nothing_else() {
        let matcher = own(&["Brokkoli"]);
        assert_eq!(
            mask(&matcher, "Ich mag keinen brokkoli."),
            "Ich mag keinen b*******."
        );
        assert_eq!(matcher.mask("fuck"), None);
    }

    #[test]
    fn klingon_has_its_list() {
        let matcher = Matcher::new(builtin_list("tlh"), &[]);
        assert_eq!(mask(&matcher, "Qu'vatlh!"), "Q*******!");
    }

    #[test]
    fn languages_without_a_list_have_none() {
        for language in ["bg", "el", "uk", "sr", "ro"] {
            assert!(builtin_list(language).is_none(), "{language}");
        }
        for language in ["de", "en", "nb", "zh-TW", "tlh"] {
            assert!(builtin_list(language).is_some(), "{language}");
        }
    }

    #[test]
    fn an_empty_matcher_changes_nothing() {
        assert_eq!(own(&[]).mask("fuck"), None);
        assert_eq!(own(&["", "  ", "!!"]).mask("!! fuck"), None);
    }

    #[test]
    fn a_long_text_is_masked_quickly() {
        let matcher = Matcher::new(
            [builtin_list("en"), builtin_list("de")]
                .into_iter()
                .flatten(),
            &[],
        );
        let text = "Ein ganz normaler Satz mit ein paar Wörtern und shit darin. ".repeat(300);
        let start = std::time::Instant::now();
        let masked = matcher.mask(&text).expect("masked");
        assert!(masked.contains("s***"));
        assert!(
            start.elapsed() < std::time::Duration::from_millis(500),
            "{:?}",
            start.elapsed()
        );
    }
}
