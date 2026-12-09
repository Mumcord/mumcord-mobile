// SPDX-License-Identifier: AGPL-3.0-only

//! Edited and deleted messages (Mumcord spec 21). The engine reports a change of a message by
//! the message's id alone and leaves it to the app to patch the message it holds. The bridge
//! does that for the apps: it remembers the messages it handed out, without their text, and
//! hands a changed one out again as a whole. An app only replaces the message with that id.

use std::collections::{HashMap, VecDeque};

use mumcord_engine::react::ReactionView;
use mumcord_engine::{ChatMessageView, MessageChange};

use super::typed::EditableParts;

/// Messages remembered at most, the oldest forgotten first: far more than an app shows at a
/// time. A message that was forgotten can still be changed while the server is connected.
const MAX_KNOWN: usize = 4000;
/// Largest pictures of a message that are remembered with it for an edit.
const MAX_KEPT_BYTES: usize = 256 * 1024;

/// A message the app got.
pub(crate) struct Known {
    /// The message without its text.
    view: ChatMessageView,
    /// What an edit replaces and what it keeps; set for an own message that can be edited.
    pub(crate) parts: Option<EditableParts>,
    /// The words a reply to the message quotes (FR-21.40).
    pub(crate) snippet: String,
}

#[derive(Default)]
pub(crate) struct KnownMessages {
    by_id: HashMap<String, Known>,
    order: VecDeque<String>,
}

impl KnownMessages {
    pub(crate) fn put(
        &mut self,
        mut view: ChatMessageView,
        parts: Option<EditableParts>,
        snippet: String,
    ) {
        view.body = String::new();
        let parts = parts.filter(|parts| parts.before.len() + parts.after.len() <= MAX_KEPT_BYTES);
        let id = view.id.clone();
        let known = Known {
            view,
            parts,
            snippet,
        };
        if self.by_id.insert(id.clone(), known).is_some() {
            return;
        }
        self.order.push_back(id);
        if self.order.len() > MAX_KNOWN
            && let Some(oldest) = self.order.pop_front()
        {
            self.by_id.remove(&oldest);
        }
    }

    /// New reaction chips of a message the app got.
    pub(crate) fn set_reactions(&mut self, message_id: &str, reactions: &[ReactionView]) {
        if let Some(known) = self.by_id.get_mut(message_id) {
            known.view.reactions = reactions.to_vec();
        }
    }

    pub(crate) fn get(&self, message_id: &str) -> Option<&Known> {
        self.by_id.get(message_id)
    }

    /// The message `change` is about as the change leaves it; `None` for a message the app
    /// never got, which therefore has nothing to replace.
    pub(crate) fn changed(&self, change: &MessageChange) -> Option<ChatMessageView> {
        let mut view = self.by_id.get(&change.message_id)?.view.clone();
        view.body.clone_from(&change.body);
        view.edited_at = change.edited_at;
        view.deleted_at = change.deleted_at;
        view.quote_keys.clone_from(&change.quote_keys);
        view.pending.clone_from(&change.pending);
        view.reported.clone_from(&change.reported);
        if view.deleted_at.is_some() {
            view.file = None;
        }
        Some(view)
    }
}

#[cfg(test)]
mod tests {
    use mumcord_engine::ConversationRef;

    use super::*;

    fn view(id: &str) -> ChatMessageView {
        ChatMessageView {
            id: id.into(),
            conversation: ConversationRef::Channel { channel_id: 1 },
            sender_name: "Maya".into(),
            sender_cert_hash: None,
            sender_session: Some(3),
            own: false,
            sent_at: 0,
            body: "the text".into(),
            dismissed_previews: Vec::new(),
            synced_from: None,
            passed_on: false,
            file: None,
            edited_at: None,
            deleted_at: None,
            quote_keys: Vec::new(),
            pending: None,
            reported: None,
            reactions: Vec::new(),
        }
    }

    #[test]
    fn the_text_of_a_message_is_not_kept() {
        let mut known = KnownMessages::default();
        known.put(view("1"), None, "the text".into());
        assert_eq!(known.get("1").expect("known").view.body, "");
    }

    #[test]
    fn the_oldest_messages_are_forgotten_first() {
        let mut known = KnownMessages::default();
        for id in 0..=MAX_KNOWN {
            known.put(view(&id.to_string()), None, String::new());
            // Handing a message out again does not count twice.
            known.put(view(&id.to_string()), None, String::new());
        }
        assert!(known.get("0").is_none());
        assert!(known.get("1").is_some());
        assert!(known.get(&MAX_KNOWN.to_string()).is_some());
        assert_eq!(known.order.len(), MAX_KNOWN);
    }

    #[test]
    fn large_pictures_are_not_remembered_for_an_edit() {
        let mut known = KnownMessages::default();
        let parts = |picture: usize| EditableParts {
            text: "caption".into(),
            quote: String::new(),
            before: "x".repeat(picture),
            after: String::new(),
        };
        known.put(view("1"), Some(parts(MAX_KEPT_BYTES)), String::new());
        known.put(view("2"), Some(parts(MAX_KEPT_BYTES + 1)), String::new());
        assert!(known.get("1").expect("known").parts.is_some());
        assert!(known.get("2").expect("known").parts.is_none());
    }
}
