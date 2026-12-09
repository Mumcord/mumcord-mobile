// SPDX-License-Identifier: AGPL-3.0-only

//! Reactions on messages (Mumcord spec 27, mobile spec FR-5.122, FR-5.123). The engine does the
//! work: it applies an own reaction at once, sends the final state after quick taps, checks the
//! limits of 20 different emoji per message and 10 per person, and passes on what others send.
//! The bridge hands out the chips and the emoji data of the picker.

use mumcord_engine::react::ReactionView;
use mumcord_store::EmojiUse;

use super::types::{Reaction, Reactor};
use super::{SharedChat, clean_name};
use crate::emoji::{self, EmojiCatalog, EmojiInfo, EmojiPicks};
use crate::engine::MumcordEngine;
use crate::error::BridgeError;
use crate::events::lock;

/// The chips of the engine as the app shows them; names are one clean line each.
pub(crate) fn reactions(views: &[ReactionView]) -> Vec<Reaction> {
    views
        .iter()
        .map(|view| Reaction {
            emoji: view.emoji.clone(),
            count: view.count,
            own: view.own,
            reactors: view
                .reactors
                .iter()
                .map(|reactor| Reactor {
                    name: clean_name(&reactor.name),
                    own: reactor.own,
                })
                .collect(),
            reporters: view.reporters.iter().map(|name| clean_name(name)).collect(),
        })
        .collect()
}

fn remember(state: &SharedChat, message_id: &str, chips: &[ReactionView]) {
    lock(state).known.set_reactions(message_id, chips);
}

#[uniffi::export]
impl MumcordEngine {
    /// Adds (`add`) or removes the user's reaction `emoji` on the stored message `message_id`
    /// of the connected server, and returns the message's chips as they are now. It shows at
    /// once; others learn the final state a second after the last tap, Mumble users never.
    /// A skin tone is part of the emoji. Fails with `NotConnected` while the server is not
    /// connected, `NotFound` for a message that is not stored, and `InvalidInput` for a
    /// deleted message, anything that is not one emoji, and a reaction over the limits (20
    /// different emoji on a message, 10 of them by the user).
    pub async fn react_to_message(
        &self,
        message_id: String,
        emoji: String,
        add: bool,
    ) -> Result<Vec<Reaction>, BridgeError> {
        let (engine, connection, state) = self.chat_parts();
        self.run(async move {
            let server = lock(&connection)
                .server
                .ok_or_else(BridgeError::not_connected)?;
            let chips = engine.message_react(server, &message_id, &emoji, add)?;
            remember(&state, &message_id, &chips);
            if add && let Some(base) = emoji::base(&emoji) {
                // Counts for the quick row and "Recently used"; the reaction stands either way.
                if engine.emoji_use(&base, EmojiUse::Reaction).is_err() {
                    tracing::warn!("saving the emoji usage failed");
                }
            }
            Ok(reactions(&chips))
        })
        .await
    }

    /// The quick row and "Recently used" of the picker, names in `language` (the desktop code
    /// of the app language). Without a skin tone: apply it with [`EmojiInfo::tones`].
    pub async fn emoji_picks(&self, language: String) -> Result<EmojiPicks, BridgeError> {
        let engine = self.engine.clone();
        self.run(async move { Ok(emoji::picks(&engine.emoji_usage()?, &language)) })
            .await
    }

    /// Emoji matching `query` in `language` and English, at most `limit` (up to 90): shortcode,
    /// then a word of the name, then a keyword; the user's most used first among equals.
    pub async fn search_emoji(
        &self,
        query: String,
        language: String,
        limit: u32,
    ) -> Result<Vec<EmojiInfo>, BridgeError> {
        let engine = self.engine.clone();
        self.run(async move {
            let usage = engine.emoji_usage().unwrap_or_else(|_| {
                tracing::warn!("reading the emoji usage failed");
                Vec::new()
            });
            Ok(emoji::search(&query, &language, limit, &usage))
        })
        .await
    }
}

/// Every emoji of the picker by category, with names in `language` (the desktop code of the
/// app language; English where a language has no name for an emoji).
#[uniffi::export]
pub fn emoji_catalog(language: String) -> EmojiCatalog {
    emoji::catalog(&language)
}

/// The names of skin tone 1 … 5 in `language` ("light skin tone"), for the skin-tone choice.
#[uniffi::export]
pub fn emoji_tone_names(language: String) -> Vec<String> {
    emoji::tone_names(&language)
}

/// The name of one emoji in `language`, a skin tone named after a colon ("thumbs up: medium
/// skin tone"), for the labels of screen readers. An unknown emoji is named by itself.
#[uniffi::export]
pub fn emoji_name(emoji: String, language: String) -> String {
    emoji::name(&emoji, &language)
}

#[cfg(test)]
mod tests {
    use mumcord_engine::react::ReactorView;

    use super::*;

    #[test]
    fn chips_carry_clean_names() {
        let view = ReactionView {
            emoji: "👍".into(),
            count: 2,
            own: true,
            reactors: vec![
                ReactorView {
                    name: "Me".into(),
                    own: true,
                },
                ReactorView {
                    name: "Maya\n\u{202e}x".into(),
                    own: false,
                },
            ],
            reporters: vec!["Bot\r".into()],
        };
        let chips = reactions(&[view]);
        assert_eq!(chips[0].emoji, "👍");
        assert_eq!(chips[0].count, 2);
        assert!(chips[0].own);
        assert_eq!(chips[0].reactors[0].name, "Me");
        assert!(chips[0].reactors[0].own);
        assert_eq!(chips[0].reactors[1].name, clean_name("Maya\n\u{202e}x"));
        assert!(!chips[0].reactors[1].name.contains('\n'));
        assert_eq!(chips[0].reporters, [clean_name("Bot\r")]);
    }
}
