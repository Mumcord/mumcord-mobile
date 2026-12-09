// SPDX-License-Identifier: AGPL-3.0-only

//! The emoji of reactions and the emoji picker (Mumcord spec 27 FR-27.2 … FR-27.12, mobile spec
//! FR-5.122, FR-5.123): the desktop's emoji list with its categories, names and search keywords
//! in every language, the skin tones, the search, the quick row and "Recently used".
//!
//! The data is the desktop's, copied from the pinned engine by `scripts/emoji_data.py` into
//! `bridge/emoji/`. These are exactly the emoji a reaction may carry. The phones draw them with
//! their own emoji font. The skin tone is one choice for the whole app
//! ([`AppSettings::emoji_skin_tone`](crate::AppSettings::emoji_skin_tone)); an app applies it
//! with [`EmojiInfo::tones`].

use std::collections::HashMap;
use std::sync::{Arc, LazyLock, Mutex};

use mumcord_store::EmojiUsage;

/// The emoji list: `{"categories": [...], "emoji": [[sequence, category, shortcode, tones?]]}`.
const LIST: &str = include_str!("../emoji/emoji.json");

macro_rules! names {
    ($($language:literal),* $(,)?) => {
        &[$(($language, include_str!(concat!("../emoji/names/", $language, ".json")))),*]
    };
}

/// Names and keywords per language, `{"<emoji>": "name|keyword|…"}`: the languages with CLDR
/// data. Klingon has none and uses English, as an emoji without a name in a language does.
const NAMES: &[(&str, &str)] = names!(
    "bg", "bs", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "ga", "hi", "hr", "hu", "is",
    "it", "ja", "ko", "lt", "lv", "mt", "nb", "nl", "pl", "pt", "ro", "sk", "sl", "sr", "sv", "tr",
    "uk", "zh", "zh-HK", "zh-TW",
);

/// The quick row until six emoji were used as reactions (FR-27.24).
pub(crate) const DEFAULT_REACTIONS: [&str; 6] = ["👍", "❤️", "😂", "😮", "😢", "🎉"];
/// Emoji in the quick row.
const QUICK: usize = 6;
/// Emoji in "Recently used" (FR-27.10).
const RECENT: usize = 18;
/// Most search results (FR-27.12).
pub(crate) const SEARCH_LIMIT: u32 = 90;
/// The five skin-tone modifiers, light to dark.
const TONES: [&str; 5] = [
    "\u{1F3FB}",
    "\u{1F3FC}",
    "\u{1F3FD}",
    "\u{1F3FE}",
    "\u{1F3FF}",
];
/// The variation selector that makes a character an emoji (U+FE0F).
const VS16: char = '\u{fe0f}';

/// The categories of the picker, in its order.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum EmojiCategory {
    Smileys,
    People,
    Animals,
    Food,
    Activities,
    Travel,
    Objects,
    Symbols,
    Flags,
}

impl EmojiCategory {
    fn of(id: &str) -> Self {
        match id {
            "smileys" => Self::Smileys,
            "people" => Self::People,
            "animals" => Self::Animals,
            "food" => Self::Food,
            "activities" => Self::Activities,
            "travel" => Self::Travel,
            "objects" => Self::Objects,
            "flags" => Self::Flags,
            _ => Self::Symbols,
        }
    }
}

/// One emoji of the picker.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EmojiInfo {
    /// The fully-qualified emoji without skin tone.
    pub emoji: String,
    /// Its five skin-tone forms, light to dark (skin tone 1 … 5); empty when it has none. With
    /// skin tone `n` the app shows and sends `tones[n - 1]`.
    pub tones: Vec<String>,
    /// The name in the asked language, English where it has none ("thumbs up").
    pub name: String,
    /// The same in every language: `thumbs_up`.
    pub shortcode: String,
    pub category: EmojiCategory,
}

/// The emoji of one category, in Unicode order.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EmojiSection {
    pub category: EmojiCategory,
    pub emoji: Vec<EmojiInfo>,
}

/// Everything the picker shows apart from "Recently used".
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EmojiCatalog {
    pub sections: Vec<EmojiSection>,
}

/// The emoji the user reaches first: the quick row and "Recently used".
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EmojiPicks {
    /// The six emoji of the quick row: the most used as reactions, then 👍 ❤️ 😂 😮 😢 🎉.
    pub quick: Vec<EmojiInfo>,
    /// Up to 18 emoji, most recent first; empty before the first use.
    pub recent: Vec<EmojiInfo>,
}

struct Entry {
    seq: String,
    category: EmojiCategory,
    shortcode: String,
    tones: Vec<String>,
}

struct List {
    entries: Vec<Entry>,
    /// Every sequence, base and tone forms, without U+FE0F → the entry and its tone (0 = none).
    by_key: HashMap<String, (usize, usize)>,
}

fn strip(text: &str) -> String {
    text.chars().filter(|&c| c != VS16).collect()
}

static LIST_DATA: LazyLock<List> = LazyLock::new(|| {
    let mut list = List {
        entries: Vec::new(),
        by_key: HashMap::new(),
    };
    let Ok(serde_json::Value::Object(doc)) = serde_json::from_str(LIST) else {
        tracing::error!("the bundled emoji list cannot be read");
        return list;
    };
    let categories: Vec<EmojiCategory> = doc
        .get("categories")
        .and_then(serde_json::Value::as_array)
        .map(|ids| {
            ids.iter()
                .map(|id| EmojiCategory::of(id.as_str().unwrap_or_default()))
                .collect()
        })
        .unwrap_or_default();
    let rows = doc.get("emoji").and_then(serde_json::Value::as_array);
    for row in rows
        .into_iter()
        .flatten()
        .filter_map(serde_json::Value::as_array)
    {
        let text = |i: usize| row.get(i).and_then(serde_json::Value::as_str);
        let (Some(seq), Some(shortcode)) = (text(0), text(2)) else {
            continue;
        };
        let category = row
            .get(1)
            .and_then(serde_json::Value::as_u64)
            .and_then(|i| categories.get(usize::try_from(i).ok()?).copied())
            .unwrap_or(EmojiCategory::Symbols);
        let tones: Vec<String> = row
            .get(3)
            .and_then(serde_json::Value::as_array)
            .map(|tones| {
                tones
                    .iter()
                    .filter_map(|t| t.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default();
        let index = list.entries.len();
        list.by_key.insert(strip(seq), (index, 0));
        for (tone, form) in tones.iter().enumerate() {
            list.by_key.insert(strip(form), (index, tone + 1));
        }
        list.entries.push(Entry {
            seq: seq.to_owned(),
            category,
            shortcode: shortcode.to_owned(),
            tones,
        });
    }
    list
});

type Names = Arc<HashMap<String, String>>;

/// The names of the languages read so far; a language is read on first use.
static LOADED: LazyLock<Mutex<HashMap<&'static str, Names>>> = LazyLock::new(Default::default);

fn names(language: &str) -> Option<Names> {
    let (code, json) = NAMES.iter().find(|(code, _)| *code == language)?;
    let mut loaded = LOADED
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    let names = loaded.entry(code).or_insert_with(|| {
        Arc::new(serde_json::from_str(json).unwrap_or_else(|_| {
            tracing::error!(language = code, "the bundled emoji names cannot be read");
            HashMap::new()
        }))
    });
    Some(names.clone())
}

/// The names of `language`, then English.
struct Words {
    own: Option<Names>,
    english: Option<Names>,
}

impl Words {
    fn of(language: &str) -> Self {
        Self {
            own: (language != "en").then(|| names(language)).flatten(),
            english: names("en"),
        }
    }

    /// `name|keyword|…` of `seq`, in the language or else in English.
    fn entry(&self, seq: &str) -> &str {
        self.own
            .as_ref()
            .and_then(|n| n.get(seq))
            .or_else(|| self.english.as_ref().and_then(|n| n.get(seq)))
            .map_or("", String::as_str)
    }

    fn name(&self, seq: &str) -> &str {
        self.entry(seq).split('|').next().unwrap_or_default()
    }

    /// The tables to search: the language and English (FR-27.3).
    fn tables(&self) -> impl Iterator<Item = &HashMap<String, String>> {
        self.own.iter().chain(self.english.iter()).map(|n| &**n)
    }
}

/// The entry of one emoji, with or without U+FE0F, and its skin tone (0 = none).
fn lookup(emoji: &str) -> Option<(&'static Entry, usize)> {
    let &(index, tone) = LIST_DATA.by_key.get(&strip(emoji))?;
    Some((&LIST_DATA.entries[index], tone))
}

fn info(entry: &Entry, words: &Words) -> EmojiInfo {
    EmojiInfo {
        emoji: entry.seq.clone(),
        tones: entry.tones.clone(),
        name: words.name(&entry.seq).to_owned(),
        shortcode: entry.shortcode.clone(),
        category: entry.category,
    }
}

/// The base form of an emoji the picker knows, without its skin tone; `None` for anything else.
pub(crate) fn base(emoji: &str) -> Option<String> {
    lookup(emoji).map(|(entry, _)| entry.seq.clone())
}

/// The name of an emoji in `language`, its skin tone named after a colon ("thumbs up: medium
/// skin tone"); an unknown emoji is named by itself.
pub(crate) fn name(emoji: &str, language: &str) -> String {
    let Some((entry, tone)) = lookup(emoji) else {
        return emoji.to_owned();
    };
    let words = Words::of(language);
    let base = words.name(&entry.seq);
    match tone.checked_sub(1).and_then(|t| TONES.get(t)) {
        Some(modifier) => format!("{base}: {}", words.name(modifier)),
        None => base.to_owned(),
    }
}

pub(crate) fn catalog(language: &str) -> EmojiCatalog {
    let words = Words::of(language);
    let mut sections: Vec<EmojiSection> = Vec::new();
    for entry in &LIST_DATA.entries {
        let info = info(entry, &words);
        match sections.last_mut() {
            Some(section) if section.category == entry.category => section.emoji.push(info),
            _ => sections.push(EmojiSection {
                category: entry.category,
                emoji: vec![info],
            }),
        }
    }
    EmojiCatalog { sections }
}

/// The names of skin tone 1 … 5 in `language` ("light skin tone").
pub(crate) fn tone_names(language: &str) -> Vec<String> {
    let words = Words::of(language);
    TONES.iter().map(|t| words.name(t).to_owned()).collect()
}

/// Lower case without accents, so "Cafe" finds "café".
fn fold(text: &str) -> String {
    use icu_normalizer::DecomposingNormalizerBorrowed;
    use icu_properties::{CodePointMapData, props::GeneralCategory};
    let marks = CodePointMapData::<GeneralCategory>::new();
    DecomposingNormalizerBorrowed::new_nfd()
        .normalize(text)
        .chars()
        .filter(|&c| {
            !matches!(
                marks.get(c),
                GeneralCategory::NonspacingMark
                    | GeneralCategory::SpacingMark
                    | GeneralCategory::EnclosingMark
            )
        })
        .flat_map(char::to_lowercase)
        .collect()
}

/// Emoji matching `query` (FR-27.12): a shortcode starting with it first, then a word of the
/// name, then a keyword; in `language` and in English; case and accents ignored. Equal matches
/// go by how often the user used them (`usage`), then in Unicode order.
pub(crate) fn search(
    query: &str,
    language: &str,
    limit: u32,
    usage: &[EmojiUsage],
) -> Vec<EmojiInfo> {
    let folded = fold(query.trim());
    let q = folded.strip_prefix(':').unwrap_or(&folded);
    if q.is_empty() {
        return Vec::new();
    }
    let code: String = q.split_whitespace().collect::<Vec<_>>().join("_");
    let words = Words::of(language);
    let uses: HashMap<&str, u32> = usage
        .iter()
        .map(|u| {
            (
                u.emoji.as_str(),
                u.text_uses.saturating_add(u.reaction_uses),
            )
        })
        .collect();
    let mut hits: Vec<(u8, u32, usize)> = Vec::new();
    for (order, entry) in LIST_DATA.entries.iter().enumerate() {
        let tier = if entry.shortcode.starts_with(&code) {
            Some(0)
        } else {
            words.tables().find_map(|table| {
                let mut parts = table.get(&entry.seq)?.split('|');
                let name = fold(parts.next().unwrap_or_default());
                if name.starts_with(q)
                    || name
                        .split(|c: char| c.is_whitespace() || matches!(c, ':' | ',' | '-'))
                        .any(|word| word.starts_with(q))
                {
                    Some(1)
                } else {
                    parts
                        .any(|keyword| fold(keyword).starts_with(q))
                        .then_some(2)
                }
            })
        };
        if let Some(tier) = tier {
            hits.push((
                tier,
                uses.get(entry.seq.as_str()).copied().unwrap_or(0),
                order,
            ));
        }
    }
    hits.sort_by(|a, b| a.0.cmp(&b.0).then(b.1.cmp(&a.1)).then(a.2.cmp(&b.2)));
    hits.into_iter()
        .take(usize::try_from(limit.min(SEARCH_LIMIT)).unwrap_or(0))
        .map(|(_, _, order)| info(&LIST_DATA.entries[order], &words))
        .collect()
}

/// The quick row and "Recently used" from the user's emoji usage (FR-27.10, FR-27.24).
pub(crate) fn picks(usage: &[EmojiUsage], language: &str) -> EmojiPicks {
    let words = Words::of(language);
    let known = |emoji: &str| lookup(emoji).map(|(entry, _)| entry);
    let mut used: Vec<&EmojiUsage> = usage.iter().filter(|u| u.reaction_uses > 0).collect();
    used.sort_by(|a, b| {
        b.reaction_uses
            .cmp(&a.reaction_uses)
            .then(b.last_used_at.cmp(&a.last_used_at))
    });
    let mut quick: Vec<&Entry> = Vec::new();
    let candidates = used
        .iter()
        .map(|u| u.emoji.as_str())
        .chain(DEFAULT_REACTIONS);
    for entry in candidates.filter_map(known) {
        if quick.len() == QUICK {
            break;
        }
        if !quick.iter().any(|q| q.seq == entry.seq) {
            quick.push(entry);
        }
    }
    // The engine hands out the usage most recent first.
    let recent = usage
        .iter()
        .filter_map(|u| known(&u.emoji))
        .take(RECENT)
        .map(|entry| info(entry, &words))
        .collect();
    EmojiPicks {
        quick: quick.into_iter().map(|entry| info(entry, &words)).collect(),
        recent,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn used(emoji: &str, reactions: u32, at: i64) -> EmojiUsage {
        EmojiUsage {
            emoji: emoji.into(),
            text_uses: 0,
            reaction_uses: reactions,
            last_used_at: at,
        }
    }

    #[test]
    fn the_list_has_every_category_and_the_tones() {
        let catalog = catalog("en");
        assert_eq!(catalog.sections.len(), 9);
        assert_eq!(catalog.sections[0].category, EmojiCategory::Smileys);
        assert_eq!(catalog.sections[8].category, EmojiCategory::Flags);
        let all: usize = catalog.sections.iter().map(|s| s.emoji.len()).sum();
        assert_eq!(all, 1923);
        assert_eq!(tone_names("en")[2], "medium skin tone");
        assert_eq!(tone_names("de")[0], "helle Hautfarbe");
        let thumbs = catalog
            .sections
            .iter()
            .flat_map(|s| &s.emoji)
            .find(|e| e.emoji == "👍")
            .expect("thumbs up");
        assert_eq!(thumbs.name, "thumbs up");
        assert_eq!(thumbs.shortcode, "thumbs_up");
        assert_eq!(thumbs.tones[2], "👍🏽");
    }

    #[test]
    fn names_follow_the_language_with_english_as_fallback() {
        assert_eq!(name("👍", "de"), "Daumen hoch");
        assert_eq!(name("👍🏽", "en"), "thumbs up: medium skin tone");
        assert_eq!(name("👍", "tlh"), "thumbs up");
        assert_eq!(name("👍", "xx"), "thumbs up");
        // Without its variation selector a heart is still the heart.
        assert_eq!(name("❤", "en"), "red heart");
        assert_eq!(name("ok", "en"), "ok");
    }

    #[test]
    fn the_base_drops_the_skin_tone() {
        assert_eq!(base("👍🏿").as_deref(), Some("👍"));
        assert_eq!(base("❤").as_deref(), Some("❤️"));
        assert_eq!(base("👍👍"), None);
    }

    #[test]
    fn search_finds_shortcodes_names_and_keywords_in_both_languages() {
        let first = |query: &str, language: &str| {
            search(query, language, 5, &[])
                .first()
                .map(|e| e.emoji.clone())
        };
        assert_eq!(first("thumbs", "en").as_deref(), Some("👍"));
        assert_eq!(first(":thumbs_up", "en").as_deref(), Some("👍"));
        // The language's own words, and English in every language.
        assert_eq!(first("Daumen hoch", "de").as_deref(), Some("👍"));
        assert_eq!(first("thumbs", "de").as_deref(), Some("👍"));
        // Accents and case do not matter.
        assert!(
            search("CAFE", "en", 90, &[])
                .iter()
                .any(|e| e.emoji == "☕")
        );
        assert!(search("zzzzqq", "en", 90, &[]).is_empty());
        assert!(search("  ", "en", 90, &[]).is_empty());
        assert!(search("a", "en", 500, &[]).len() <= 90);
    }

    #[test]
    fn search_puts_used_emoji_first_among_equal_matches() {
        let plain: Vec<String> = search("heart", "en", 90, &[])
            .into_iter()
            .map(|e| e.emoji)
            .collect();
        let favourite = plain.last().expect("hearts").clone();
        let usage = [used(&favourite, 3, 1)];
        let ranked = search("heart", "en", 90, &usage);
        let tier_of_favourite = ranked.iter().position(|e| e.emoji == favourite);
        assert!(tier_of_favourite < plain.iter().position(|e| *e == favourite));
    }

    #[test]
    fn the_quick_row_is_the_most_used_reactions_then_the_defaults() {
        let quick = |usage: &[EmojiUsage]| -> Vec<String> {
            picks(usage, "en")
                .quick
                .into_iter()
                .map(|e| e.emoji)
                .collect()
        };
        assert_eq!(quick(&[]), DEFAULT_REACTIONS);
        let usage = [
            used("🔥", 1, 5),
            used("🙏", 4, 1),
            used("👍", 2, 2),
            used("🍕", 0, 9),
        ];
        assert_eq!(quick(&usage), ["🙏", "👍", "🔥", "❤️", "😂", "😮"]);
    }

    #[test]
    fn recently_used_keeps_the_order_and_stops_at_eighteen() {
        let usage: Vec<EmojiUsage> = catalog("en").sections[0]
            .emoji
            .iter()
            .take(20)
            .enumerate()
            .map(|(i, e)| used(&e.emoji, 0, 100 - i64::try_from(i).unwrap_or(0)))
            .collect();
        let recent = picks(&usage, "en").recent;
        assert_eq!(recent.len(), 18);
        assert_eq!(recent[0].emoji, usage[0].emoji);
        assert!(picks(&[], "en").recent.is_empty());
    }
}
