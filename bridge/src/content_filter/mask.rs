// SPDX-License-Identifier: AGPL-3.0-only

//! What the content filter masks in the values the bridge hands out. Only text that is read:
//! ids, addresses, file names and texts for editing stay as they are.

use super::matcher::Matcher;
use crate::chat::{
    BlockedPerson, ChatMessage, ChatNotification, ChatPage, ContentBlock, Conversation,
    LinkPreview, MessageContent, MessageRequest, MessageRequests, Reaction, ReplyQuote,
    SentChatRequest, Span,
};
use crate::events::BridgeEvent;
use crate::files::FileCard;
use crate::types::{ActivityEntry, BridgeSnapshot, Person, Profile, ServerState};

/// A value the content filter masks in place.
pub(crate) trait Masked {
    fn mask(&mut self, matcher: &Matcher);
}

impl Masked for String {
    fn mask(&mut self, matcher: &Matcher) {
        if let Some(masked) = matcher.mask(self) {
            *self = masked;
        }
    }
}

impl<T: Masked> Masked for Option<T> {
    fn mask(&mut self, matcher: &Matcher) {
        if let Some(value) = self {
            value.mask(matcher);
        }
    }
}

impl<T: Masked> Masked for Vec<T> {
    fn mask(&mut self, matcher: &Matcher) {
        for value in self {
            value.mask(matcher);
        }
    }
}

impl Masked for Span {
    fn mask(&mut self, matcher: &Matcher) {
        self.text.mask(matcher);
    }
}

impl Masked for ContentBlock {
    fn mask(&mut self, matcher: &Matcher) {
        match self {
            Self::Paragraph { spans } | Self::Quote { spans } => spans.mask(matcher),
            Self::Code { text } => text.mask(matcher),
            Self::Image { .. } => {}
        }
    }
}

impl Masked for ReplyQuote {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
        self.snippet.mask(matcher);
    }
}

impl Masked for MessageContent {
    fn mask(&mut self, matcher: &Matcher) {
        self.reply.mask(matcher);
        self.blocks.mask(matcher);
    }
}

impl Masked for Reaction {
    fn mask(&mut self, matcher: &Matcher) {
        for reactor in &mut self.reactors {
            reactor.name.mask(matcher);
        }
    }
}

impl Masked for FileCard {
    fn mask(&mut self, matcher: &Matcher) {
        self.sender_name.mask(matcher);
    }
}

/// Not [`ChatMessage::edit`]: the own text offered for editing stays as it was written.
impl Masked for ChatMessage {
    fn mask(&mut self, matcher: &Matcher) {
        self.sender_name.mask(matcher);
        self.content.mask(matcher);
        self.quote.mask(matcher);
        self.reactions.mask(matcher);
        self.file.mask(matcher);
    }
}

impl Masked for ChatPage {
    fn mask(&mut self, matcher: &Matcher) {
        self.messages.mask(matcher);
    }
}

impl Masked for Conversation {
    fn mask(&mut self, matcher: &Matcher) {
        self.peer_name.mask(matcher);
        self.last.mask(matcher);
    }
}

impl Masked for MessageRequest {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
        self.note.mask(matcher);
        self.messages.mask(matcher);
    }
}

impl Masked for SentChatRequest {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
    }
}

impl Masked for MessageRequests {
    fn mask(&mut self, matcher: &Matcher) {
        self.incoming.mask(matcher);
        self.sent.mask(matcher);
    }
}

impl Masked for BlockedPerson {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
    }
}

impl Masked for ChatNotification {
    fn mask(&mut self, matcher: &Matcher) {
        self.sender_name.mask(matcher);
        self.preview.mask(matcher);
    }
}

impl Masked for LinkPreview {
    fn mask(&mut self, matcher: &Matcher) {
        self.site_name.mask(matcher);
        self.title.mask(matcher);
        self.description.mask(matcher);
        if let Some(player) = &mut self.player {
            player.by.mask(matcher);
        }
    }
}

/// Not [`Profile::comment_text`]: the user's own comment is edited as written.
impl Masked for Profile {
    fn mask(&mut self, matcher: &Matcher) {
        self.comment.mask(matcher);
    }
}

impl Masked for Person {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
    }
}

impl Masked for ServerState {
    fn mask(&mut self, matcher: &Matcher) {
        self.people.mask(matcher);
    }
}

impl Masked for BridgeSnapshot {
    fn mask(&mut self, matcher: &Matcher) {
        self.server.mask(matcher);
    }
}

impl Masked for ActivityEntry {
    fn mask(&mut self, matcher: &Matcher) {
        self.name.mask(matcher);
        self.actor_name.mask(matcher);
        self.reason.mask(matcher);
    }
}

impl Masked for BridgeEvent {
    fn mask(&mut self, matcher: &Matcher) {
        match self {
            Self::ServerSynced { server } => server.mask(matcher),
            Self::PersonChanged { person } => person.mask(matcher),
            Self::ChatMessageReceived { message } | Self::ChatMessageChanged { message } => {
                message.mask(matcher);
            }
            Self::ChatReactionsChanged { reactions, .. } => reactions.mask(matcher),
            Self::ChatNotification { notification } => notification.mask(matcher),
            Self::MessageRequestsChanged { requests } => requests.mask(matcher),
            Self::BlockedPeopleChanged { people } => people.mask(matcher),
            Self::ActivityAdded { entry } => entry.mask(matcher),
            Self::FileCardChanged { card } => card.mask(matcher),
            Self::ContentFilterChanged {
                people, activity, ..
            } => {
                people.mask(matcher);
                activity.mask(matcher);
            }
            // No text of other people.
            Self::ServersChanged { .. }
            | Self::ConnectionChanged { .. }
            | Self::CertificatePromptRequired { .. }
            | Self::ChannelsChanged { .. }
            | Self::ChannelRemoved { .. }
            | Self::PersonRemoved { .. }
            | Self::ChannelPasswordChanged { .. }
            | Self::ActionDenied { .. }
            | Self::AudioWantedChanged { .. }
            | Self::InputLevelChanged { .. }
            | Self::ChatUnreadChanged { .. }
            | Self::IdentitiesChanged { .. }
            | Self::WhisperEnded
            | Self::MobileSettingsChanged { .. }
            | Self::ProfileChanged { .. }
            | Self::AppSettingsChanged { .. }
            | Self::ThemesChanged { .. }
            | Self::StreamsChanged { .. }
            | Self::DirectConnectionsQuestion
            | Self::OwnCameraChanged { .. }
            | Self::ServerInfoChanged
            | Self::PersonConnectionChanged { .. }
            | Self::FileChipChanged { .. }
            | Self::VoiceSettingsChanged => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chat::{ChatId, EditOffer};

    fn matcher() -> Matcher {
        Matcher::new([], &["zonk".to_owned()])
    }

    fn span(text: &str) -> Span {
        Span {
            text: text.to_owned(),
            bold: false,
            italic: false,
            underline: false,
            strikethrough: false,
            code: false,
            link: None,
            mention: false,
        }
    }

    fn content(text: &str) -> MessageContent {
        MessageContent {
            reply: Some(ReplyQuote {
                name: "zonk".into(),
                snippet: "said zonk".into(),
            }),
            blocks: vec![
                ContentBlock::Paragraph {
                    spans: vec![span(text)],
                },
                ContentBlock::Code { text: text.into() },
            ],
            truncated: false,
        }
    }

    #[test]
    fn a_message_is_masked_but_its_edit_text_stays() {
        let mut message = ChatMessage {
            id: "1".into(),
            chat: ChatId::Channel { channel_id: 0 },
            sender_name: "Zonk".into(),
            sender_session: Some(1),
            sender_cert_hash: None,
            own: true,
            sent_at_ms: 0,
            blocked: false,
            mentions_me: false,
            content: content("a zonk here"),
            quote: ReplyQuote {
                name: "Zonk".into(),
                snippet: "zonk".into(),
            },
            edit: EditOffer::Text {
                text: "a zonk here".into(),
            },
            edited_at_ms: None,
            deleted: false,
            pending_change: None,
            quote_keys: Vec::new(),
            reply_key: None,
            dismissed_previews: Vec::new(),
            file: None,
            reactions: Vec::new(),
            can_react: true,
        };
        message.mask(&matcher());
        assert_eq!(message.sender_name, "Z***");
        assert_eq!(message.content, {
            let mut expected = content("a z*** here");
            expected.reply = Some(ReplyQuote {
                name: "z***".into(),
                snippet: "said z***".into(),
            });
            expected
        });
        assert_eq!(message.quote.snippet, "z***");
        assert_eq!(
            message.edit,
            EditOffer::Text {
                text: "a zonk here".into()
            }
        );
    }

    #[test]
    fn a_profile_shows_the_comment_masked_and_edits_it_as_written() {
        let mut profile = Profile {
            comment: Some(content("zonk")),
            comment_text: "zonk".into(),
            comment_images: Vec::new(),
            avatar: None,
        };
        profile.mask(&matcher());
        let Some(ContentBlock::Paragraph { spans }) =
            profile.comment.as_ref().map(|c| c.blocks[0].clone())
        else {
            panic!("paragraph");
        };
        assert_eq!(spans[0].text, "z***");
        assert_eq!(profile.comment_text, "zonk");
    }

    #[test]
    fn link_previews_mask_title_and_description_but_not_the_address() {
        let mut preview = LinkPreview {
            url: "https://zonk.example/zonk".into(),
            host: "zonk.example".into(),
            site_name: None,
            title: Some("All about zonk".into()),
            description: Some("Zonk!".into()),
            image: None,
            player: None,
        };
        preview.mask(&matcher());
        assert_eq!(preview.title.as_deref(), Some("All about z***"));
        assert_eq!(preview.description.as_deref(), Some("Z***!"));
        assert_eq!(preview.url, "https://zonk.example/zonk");
        assert_eq!(preview.host, "zonk.example");
    }
}
