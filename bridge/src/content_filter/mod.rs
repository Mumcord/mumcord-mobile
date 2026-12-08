// SPDX-License-Identifier: AGPL-3.0-only

//! The content filter (mobile spec FR-5.151, FR-5.152, decision D-31): "Hide offensive words".
//!
//! Off by default. When on, the bridge masks the words of the built-in list of the app's
//! language, the English list and the user's own words (`f***`) in everything it hands out for
//! reading: channel and private messages, link preview titles and descriptions, names of
//! people and their comments, the activity log and notifications. It masks only what crosses
//! the bridge; what is stored stays unchanged, so turning the filter off shows the original
//! text again. What the user edits is never masked: the text of an own message offered for
//! editing ([`crate::EditOffer`]), the own comment's edit text ([`crate::Profile::comment_text`])
//! and mention candidates, whose name is what gets typed.
//!
//! Everything runs on the phone and works with any Mumble server: no text and no list leaves
//! the device. The settings are a small file of their own in the app's data folder, next to the
//! engine's database: the setting belongs to the phone apps, and the desktop does not use it.
//! The desktop issue Mumcord/mumcord#1040 could later move the lists, the matcher and the
//! setting into the engine, so both clients share them.
//!
//! The built-in lists are the LDNOOBW lists (CC-BY-4.0, `bridge/wordlists/`); a language
//! without a list uses English and the own words. "Import standard list" copies the built-in
//! words the filter uses into the own words, so the user sees every word and can change them.

mod mask;
mod matcher;

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use serde_json::{Value, json};

use crate::engine::MumcordEngine;
use crate::error::BridgeError;
use crate::events::{BridgeEvent, lock};

pub(crate) use mask::Masked;
use matcher::{Matcher, builtin_list, list_entries, too_common};

/// The file in the data folder that keeps the settings.
const FILE: &str = "content_filter.json";
/// At most this many own words: room for an imported standard list (English and the largest
/// other list together have about 730 entries) and words of the user's own.
const MAX_OWN_WORDS: usize = 1000;
/// An own word (or phrase) has at most this many characters.
const MAX_WORD_CHARS: usize = 64;

/// "Hide offensive words" in Settings → Chat.
#[derive(Debug, Clone, PartialEq, Eq, Default, uniffi::Record)]
pub struct ContentFilterSettings {
    /// Off after a fresh install.
    pub enabled: bool,
    /// The user's own words and phrases, in the order they were added. Matched like the
    /// built-in ones: whole words, upper and lower case alike.
    pub own_words: Vec<String>,
}

struct FilterState {
    settings: ContentFilterSettings,
    /// The language the app shows (desktop code); `None` until the app told it.
    language: Option<String>,
    /// Compiled while the filter is on.
    matcher: Option<Arc<Matcher>>,
}

impl FilterState {
    /// The built-in lists the filter uses: English and the list of the shown language.
    fn lists(&self) -> impl Iterator<Item = &'static str> {
        let shown = self
            .language
            .as_deref()
            .filter(|language| *language != "en")
            .and_then(builtin_list);
        [builtin_list("en"), shown].into_iter().flatten()
    }

    fn compile(&mut self) {
        self.matcher = self
            .settings
            .enabled
            .then(|| Arc::new(Matcher::new(self.lists(), &self.settings.own_words)));
    }

    /// The entries of [`Self::lists`] the matcher uses, as own words would be saved, without
    /// those among the own words already (whatever their case) and without repeats.
    fn standard_words(&self) -> Vec<String> {
        let mut known: HashSet<String> = self
            .settings
            .own_words
            .iter()
            .map(|word| word.to_lowercase())
            .collect();
        self.lists()
            .flat_map(list_entries)
            .filter(|entry| !too_common(entry))
            .filter_map(|entry| clean_word(entry).ok().flatten())
            .filter(|word| known.insert(word.to_lowercase()))
            .collect()
    }
}

/// The filter as the event thread and the commands share it.
#[derive(Clone)]
pub(crate) struct SharedFilter {
    state: Arc<Mutex<FilterState>>,
    file: PathBuf,
}

impl SharedFilter {
    /// Reads the saved settings; a missing file is the default (off), an unreadable one is
    /// logged and treated as missing.
    pub(crate) fn load(data_dir: &Path) -> Self {
        let file = data_dir.join(FILE);
        let settings = match std::fs::read(&file) {
            Ok(bytes) => parse(&bytes).unwrap_or_else(|| {
                tracing::warn!("content filter settings unreadable; using the defaults");
                ContentFilterSettings::default()
            }),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                ContentFilterSettings::default()
            }
            Err(error) => {
                tracing::warn!(kind = ?error.kind(), "content filter settings unreadable; using the defaults");
                ContentFilterSettings::default()
            }
        };
        let mut state = FilterState {
            settings,
            language: None,
            matcher: None,
        };
        state.compile();
        Self {
            state: Arc::new(Mutex::new(state)),
            file,
        }
    }

    pub(crate) fn settings(&self) -> ContentFilterSettings {
        lock(&self.state).settings.clone()
    }

    fn standard_words(&self) -> Vec<String> {
        lock(&self.state).standard_words()
    }

    /// `value` as the app shows it: masked while the filter is on.
    pub(crate) fn mask<T: Masked>(&self, mut value: T) -> T {
        let matcher = lock(&self.state).matcher.clone();
        if let Some(matcher) = matcher {
            value.mask(&matcher);
        }
        value
    }

    /// Saves cleaned settings and compiles them; `false` when nothing changed.
    fn save(&self, settings: ContentFilterSettings) -> Result<bool, BridgeError> {
        let mut state = lock(&self.state);
        if state.settings == settings {
            return Ok(false);
        }
        let json = json!({ "enabled": settings.enabled, "own_words": settings.own_words });
        // Written next to the file and renamed over it, so a crash never leaves half a file.
        let partial = self.file.with_extension("json.partial");
        std::fs::write(&partial, json.to_string())
            .and_then(|()| std::fs::rename(&partial, &self.file))
            .map_err(|e| {
                BridgeError::internal(format!("saving the content filter failed: {}", e.kind()))
            })?;
        state.settings = settings;
        state.compile();
        Ok(true)
    }

    /// Takes the shown language; `true` when the filter's lists changed.
    fn set_language(&self, language: String) -> bool {
        let mut state = lock(&self.state);
        if state.language.as_deref() == Some(language.as_str()) {
            return false;
        }
        state.language = Some(language);
        state.compile();
        state.settings.enabled
    }
}

fn parse(bytes: &[u8]) -> Option<ContentFilterSettings> {
    let value: Value = serde_json::from_slice(bytes).ok()?;
    let enabled = value.get("enabled")?.as_bool()?;
    let own_words = value
        .get("own_words")?
        .as_array()?
        .iter()
        .filter_map(|word| word.as_str().map(str::to_owned))
        .collect();
    Some(ContentFilterSettings { enabled, own_words })
}

/// The settings as they are saved: own words trimmed, inner spaces collapsed, blanks and
/// repeats (whatever their case) dropped. Fails for a word that is too long or has no letter,
/// digit or symbol, and for too many words.
fn clean(settings: ContentFilterSettings) -> Result<ContentFilterSettings, BridgeError> {
    let mut own_words: Vec<String> = Vec::new();
    for word in settings.own_words {
        let Some(word) = clean_word(&word)? else {
            continue;
        };
        let lower = word.to_lowercase();
        if !own_words.iter().any(|known| known.to_lowercase() == lower) {
            own_words.push(word);
        }
    }
    if own_words.len() > MAX_OWN_WORDS {
        return Err(BridgeError::invalid("too many own words"));
    }
    Ok(ContentFilterSettings {
        enabled: settings.enabled,
        own_words,
    })
}

/// One own word as it is saved: trimmed, inner spaces collapsed; `None` for a blank one. Fails
/// for a word that is too long or has no letter, digit or symbol.
fn clean_word(word: &str) -> Result<Option<String>, BridgeError> {
    let word = word.split_whitespace().collect::<Vec<_>>().join(" ");
    if word.is_empty() {
        return Ok(None);
    }
    if word.chars().count() > MAX_WORD_CHARS {
        return Err(BridgeError::invalid("the word is too long"));
    }
    if Matcher::new([], std::slice::from_ref(&word)).is_empty() {
        return Err(BridgeError::invalid("not a word"));
    }
    Ok(Some(word))
}

#[uniffi::export]
impl MumcordEngine {
    /// The content filter's settings ("Hide offensive words", the own words).
    pub fn content_filter(&self) -> ContentFilterSettings {
        self.filter.settings()
    }

    /// Saves the content filter's settings and returns them as saved (own words cleaned, see
    /// [`ContentFilterSettings::own_words`]). Fails with `InvalidInput` for an own word longer
    /// than 64 characters or without a letter, and for more than 1000 own words. A change
    /// arrives as [`BridgeEvent::ContentFilterChanged`]; then read again what is shown of chats,
    /// previews and profiles.
    pub async fn set_content_filter(
        &self,
        settings: ContentFilterSettings,
    ) -> Result<ContentFilterSettings, BridgeError> {
        let settings = clean(settings)?;
        let (filter, events, connection) = (
            self.filter.clone(),
            self.saved.events.clone(),
            self.connection.clone(),
        );
        self.run(async move {
            if filter.save(settings)? {
                let _ = events.send(changed(&filter, &connection));
            }
            Ok(filter.settings())
        })
        .await
    }

    /// "Import standard list" on the own words page: the words of the built-in lists the filter
    /// uses now (the shown language's and English), as own words would be saved, without those
    /// among the own words already, in list order. Needs no network: the lists are part of the
    /// app. The app asks to confirm with their number, then adds them to the own words with
    /// [`Self::set_content_filter`].
    pub fn content_filter_standard_words(&self) -> Vec<String> {
        self.filter.standard_words()
    }

    /// The language the app shows, as the desktop's code (`de`, `zh-TW`): the content filter
    /// uses its built-in list besides the English one. Call it at start and whenever the
    /// language changes. A change while the filter is on arrives as
    /// [`BridgeEvent::ContentFilterChanged`].
    pub fn set_content_filter_language(&self, language: String) {
        if self.filter.set_language(language) {
            let _ = self
                .saved
                .events
                .send(changed(&self.filter, &self.connection));
        }
    }
}

/// The event of a changed filter, with the people and the activity log of the connection
/// unmasked: the event thread masks them with the new filter on the way out.
fn changed(filter: &SharedFilter, connection: &crate::events::SharedConnection) -> BridgeEvent {
    let connection = lock(connection);
    BridgeEvent::ContentFilterChanged {
        settings: filter.settings(),
        people: connection.people_now(),
        activity: connection.activity.newest_first(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings(enabled: bool, words: &[&str]) -> ContentFilterSettings {
        ContentFilterSettings {
            enabled,
            own_words: words.iter().map(|w| (*w).to_owned()).collect(),
        }
    }

    #[test]
    fn it_is_off_after_a_fresh_install_and_masks_nothing() {
        let dir = tempfile::tempdir().expect("dir");
        let filter = SharedFilter::load(dir.path());
        assert_eq!(filter.settings(), settings(false, &[]));
        assert_eq!(filter.mask("fuck".to_owned()), "fuck");
    }

    #[test]
    fn settings_survive_a_restart_and_turning_off_shows_the_original() {
        let dir = tempfile::tempdir().expect("dir");
        let filter = SharedFilter::load(dir.path());
        assert!(filter.save(settings(true, &["Brokkoli"])).expect("save"));
        assert_eq!(
            filter.mask("brokkoli and fuck".to_owned()),
            "b******* and f***"
        );
        assert!(!filter.save(settings(true, &["Brokkoli"])).expect("same"));

        let again = SharedFilter::load(dir.path());
        assert_eq!(again.settings(), settings(true, &["Brokkoli"]));
        assert!(again.save(settings(false, &["Brokkoli"])).expect("off"));
        assert_eq!(
            again.mask("brokkoli and fuck".to_owned()),
            "brokkoli and fuck"
        );
    }

    #[test]
    fn the_shown_language_adds_its_list_to_english() {
        let dir = tempfile::tempdir().expect("dir");
        let filter = SharedFilter::load(dir.path());
        filter.save(settings(true, &[])).expect("on");
        assert_eq!(filter.mask("Arschloch fuck".to_owned()), "Arschloch f***");
        assert!(filter.set_language("de".to_owned()));
        assert!(!filter.set_language("de".to_owned()));
        assert_eq!(filter.mask("Arschloch fuck".to_owned()), "A******** f***");
        // A language without a list keeps English.
        filter.set_language("uk".to_owned());
        assert_eq!(filter.mask("Arschloch fuck".to_owned()), "Arschloch f***");
    }

    #[test]
    fn the_standard_words_are_the_lists_in_use_without_the_own_words() {
        let dir = tempfile::tempdir().expect("dir");
        let filter = SharedFilter::load(dir.path());
        let english = filter.standard_words();
        assert!(english.iter().any(|word| word == "fuck"));
        assert!(!english.iter().any(|word| word == "arschloch"));
        // Entries the matcher leaves out (single letters, numbers) are not offered.
        assert!(english.iter().all(|word| !too_common(word)));

        filter.set_language("de".to_owned());
        let german = filter.standard_words();
        assert!(german.iter().any(|word| word == "arschloch"));
        assert!(german.len() > english.len());
        let mut lower: Vec<String> = german.iter().map(|w| w.to_lowercase()).collect();
        lower.sort();
        lower.dedup();
        assert_eq!(lower.len(), german.len(), "each word once");

        // Importing them all is accepted, and afterwards nothing is left to import.
        filter
            .save(clean(settings(false, &["FUCK"])).expect("clean"))
            .expect("save");
        let rest = filter.standard_words();
        assert!(!rest.iter().any(|word| word.eq_ignore_ascii_case("fuck")));
        let mut all = filter.settings();
        all.own_words.extend(rest);
        let all = clean(all).expect("the lists fit into the own words");
        filter.save(all).expect("save");
        assert!(filter.standard_words().is_empty());
    }

    #[test]
    fn every_language_with_english_fits_into_the_own_words() {
        let dir = tempfile::tempdir().expect("dir");
        let filter = SharedFilter::load(dir.path());
        for language in [
            "cs", "da", "de", "es", "fi", "fr", "hi", "hu", "it", "ja", "ko", "nb", "nl", "pl",
            "pt", "sv", "tlh", "tr", "zh",
        ] {
            filter.set_language(language.to_owned());
            let words = filter.standard_words();
            assert!(words.len() <= MAX_OWN_WORDS, "{language}: {}", words.len());
            clean(settings(
                true,
                &words.iter().map(String::as_str).collect::<Vec<_>>(),
            ))
            .unwrap_or_else(|_| panic!("{language}: a list word is refused"));
        }
    }

    #[test]
    fn a_broken_file_is_the_default() {
        let dir = tempfile::tempdir().expect("dir");
        std::fs::write(dir.path().join(FILE), b"{not json").expect("write");
        assert_eq!(
            SharedFilter::load(dir.path()).settings(),
            settings(false, &[])
        );
    }

    #[test]
    fn own_words_are_cleaned() {
        let cleaned = clean(settings(
            true,
            &["  bad   word ", "", "Bad Word", "zonk", "   "],
        ))
        .expect("clean");
        assert_eq!(cleaned, settings(true, &["bad word", "zonk"]));
        assert!(clean(settings(true, &["!!!"])).is_err());
        assert!(clean(settings(true, &[&"a".repeat(65)])).is_err());
        let many: Vec<String> = (0..1001).map(|i| format!("word{i}")).collect();
        assert!(
            clean(ContentFilterSettings {
                enabled: true,
                own_words: many
            })
            .is_err()
        );
    }
}
