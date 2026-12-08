// SPDX-License-Identifier: AGPL-3.0-only

//! Chat: channel chat, private conversations, message requests, blocking, images and GIF
//! favourites, as the engine has them, in a form the phone apps can show safely.
//!
//! The engine routes, sanitises, stores and counts; `content` turns its sanitised HTML into the
//! safe model, `wire` holds the conventions shared with the desktop app (replies, mentions,
//! typed text), `images` the image limits, `api` the commands.

mod api;
mod changes;
mod content;
mod images;
mod previews;
mod reactions;
pub use reactions::{emoji_catalog, emoji_name, emoji_tone_names};
mod typed;
mod types;
mod wire;

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use mumcord_engine::{
    ChatMessageView, ConnState, ConversationRef, Engine, EngineEvent, MessageChange,
    MessageRequestView, PendingChangeKind as EnginePendingKind,
    PendingChangeState as EnginePendingState, PendingChangeView, PmRequestsView, QuoteRef,
    ServerId, UserView,
};
use mumcord_store::BlockedUser;

pub use types::{
    BlockedPerson, ChatId, ChatLimits, ChatMessage, ChatNotification, ChatPage, ChatUnread,
    ContentBlock, Conversation, EditOffer, GifFavourite, ImageData, ImageRef, LinkKind,
    MentionCandidate, MessageContent, MessageRequest, MessageRequests, NotificationKind,
    PendingChange, PendingChangeKind, PendingChangeState, PrivateMessageRule,
    PrivateMessageSettings, Reaction, Reactor, ReplyQuote, SafeLink, SentChatRequest, Span,
};
// For the content filter, which masks the texts of a preview.
pub(crate) use types::LinkPreview;

use crate::events::{BridgeEvent, Connection, SharedConnection, lock};
use changes::KnownMessages;
use images::ImageCache;
use typed::EditSource;

/// Longest name passed on; Mumble names are much shorter.
const MAX_NAME_CHARS: usize = 128;
/// Longest preview of a notification.
const PREVIEW_CHARS: usize = 140;
/// Stored messages looked at to find the original of a reply.
const REPLY_HISTORY: u32 = 100;

/// What the bridge keeps about the chat of the current connection.
#[derive(Default)]
pub(crate) struct ChatState {
    /// The chat on screen, as the app last said.
    pub(crate) open: Option<ChatId>,
    pub(crate) unread: HashMap<ChatId, u32>,
    /// The user's name, and the names they had earlier in this session: a rename must not hide
    /// mentions that were meant for them.
    own_name: Option<String>,
    earlier_names: Vec<String>,
    blocked: Vec<BlockedUser>,
    /// `@all` and `@channel` are switched off for this server.
    group_mentions_muted: bool,
    pub(crate) images: ImageCache,
    /// The messages the app got, for handing them out again when they change.
    pub(crate) known: KnownMessages,
    /// The server shows plain text only, as it last said: decides how an edit made while it is
    /// not connected is written.
    plain_text_only: bool,
}

pub(crate) type SharedChat = Arc<Mutex<ChatState>>;

impl ChatState {
    pub(crate) fn unread_list(&self) -> Vec<ChatUnread> {
        let mut list: Vec<ChatUnread> = self
            .unread
            .iter()
            .filter(|(_, count)| **count > 0)
            .map(|(chat, count)| ChatUnread {
                chat: chat.clone(),
                count: *count,
            })
            .collect();
        list.sort_by_key(|unread| format!("{:?}", unread.chat));
        list
    }
}

pub(crate) fn chat_id(conversation: &ConversationRef) -> ChatId {
    match conversation {
        ConversationRef::Channel { channel_id } => ChatId::Channel {
            channel_id: *channel_id,
        },
        ConversationRef::Private { cert_hash } => ChatId::Person {
            cert_hash: cert_hash.clone(),
        },
        ConversationRef::PrivateSession { session } => ChatId::Session { session: *session },
    }
}

pub(crate) fn conversation(chat: &ChatId) -> ConversationRef {
    match chat {
        ChatId::Channel { channel_id } => ConversationRef::Channel {
            channel_id: *channel_id,
        },
        ChatId::Person { cert_hash } => ConversationRef::Private {
            cert_hash: cert_hash.clone(),
        },
        ChatId::Session { session } => ConversationRef::PrivateSession { session: *session },
    }
}

pub(crate) fn clean_name(name: &str) -> String {
    content::clean_label(name)
        .chars()
        .take(MAX_NAME_CHARS)
        .collect()
}

/// The user as the chat rules need them.
pub(crate) struct Me {
    server: ServerId,
    name: Option<String>,
    earlier_names: Vec<String>,
    channel: Option<u32>,
    cert_hash: Option<String>,
    group_mentions_muted: bool,
    blocked: Vec<BlockedUser>,
}

impl Me {
    /// Nothing is known about the user before the server is synced.
    pub(crate) fn of(connection: &SharedConnection, chat: &SharedChat) -> Option<Self> {
        let (server, own) = {
            let connection = lock(connection);
            (connection.server?, connection.own_user().cloned())
        };
        let chat = lock(chat);
        Some(Self {
            server,
            name: own.as_ref().map(|user| user.name.clone()),
            earlier_names: chat.earlier_names.clone(),
            channel: own.as_ref().map(|user| user.channel_id),
            cert_hash: own.and_then(|user| user.cert_hash),
            group_mentions_muted: chat.group_mentions_muted,
            blocked: chat.blocked.clone(),
        })
    }

    fn blocks(&self, cert_hash: Option<&str>, name: &str) -> bool {
        self.cert_hash.as_deref().is_some_and(|own| {
            self.blocked
                .iter()
                .any(|block| block.covers(own, self.server, cert_hash, name))
        })
    }

    /// Every `@word` that means the user in `chat`.
    fn mention_names(&self, chat: &ChatId) -> Vec<String> {
        let mut names: Vec<String> = self.name.iter().cloned().collect();
        names.extend(self.earlier_names.iter().cloned());
        if let (ChatId::Channel { channel_id }, false) = (chat, self.group_mentions_muted) {
            names.push("all".to_owned());
            // `@channel` is for the people in the channel, not for those who only listen to it.
            if Some(*channel_id) == self.channel {
                names.push("channel".to_owned());
            }
        }
        names
    }
}

/// Whether the server shows HTML; while it is not connected, what it last said.
pub(crate) fn allow_html(engine: &Engine, server: ServerId, chat: &SharedChat) -> bool {
    match engine.snapshot_of(server) {
        Some(snapshot) => {
            lock(chat).plain_text_only = !snapshot.info.allow_html;
            snapshot.info.allow_html
        }
        None => !lock(chat).plain_text_only,
    }
}

fn pending_change(pending: &PendingChangeView) -> PendingChange {
    PendingChange {
        kind: match pending.kind {
            EnginePendingKind::Edit => PendingChangeKind::Edit,
            EnginePendingKind::Delete => PendingChangeKind::Delete,
        },
        state: match pending.state {
            EnginePendingState::Waiting => PendingChangeState::Waiting,
            EnginePendingState::Refused => PendingChangeState::Refused,
            EnginePendingState::Expired => PendingChangeState::Expired,
        },
    }
}

/// The key of the quote each reply among `drafts` carries (FR-21.40), in their order. The
/// drafts are messages of one chat. Without the connection the keys of a channel cannot be
/// made; the replies then show their quoted words.
fn reply_keys(engine: &Engine, server: ServerId, drafts: &[Draft]) -> Vec<Option<String>> {
    let mut keys = vec![None; drafts.len()];
    let replies: Vec<(usize, QuoteRef)> = drafts
        .iter()
        .enumerate()
        .filter_map(|(index, draft)| {
            let quote = draft.parsed.content.reply.as_ref()?;
            Some((
                index,
                QuoteRef {
                    name: quote.name.clone(),
                    snippet: quote.snippet.clone(),
                },
            ))
        })
        .collect();
    let Some((first, _)) = replies.first() else {
        return keys;
    };
    let quotes: Vec<QuoteRef> = replies.iter().map(|(_, quote)| quote.clone()).collect();
    if let Ok(found) = engine.quote_keys(server, &drafts[*first].view.conversation, &quotes) {
        for ((index, _), key) in replies.iter().zip(found) {
            keys[*index] = Some(key);
        }
    }
    keys
}

/// A message on its way to the app: read, but not yet judged against the others.
pub(crate) struct Draft {
    view: ChatMessageView,
    parsed: content::Parsed,
    text: String,
}

impl Draft {
    pub(crate) fn new(view: ChatMessageView) -> Self {
        let parsed = content::parse(&view.body);
        let text = content::plain_text(&parsed.content);
        Self { view, parsed, text }
    }

    fn candidate(&self) -> wire::Candidate<'_> {
        wire::Candidate {
            id: &self.view.id,
            own: self.view.own,
            sender_name: &self.view.sender_name,
            text: &self.text,
        }
    }

    /// Whether finding out if this is a reply to an own message needs the earlier messages.
    fn quotes(&self, me: &Me) -> bool {
        !self.view.own
            && self.parsed.content.reply.as_ref().is_some_and(|quote| {
                me.name
                    .as_deref()
                    .is_some_and(|name| wire::capped(name, "").name == quote.name)
            })
    }

    /// Whether "Edit" can be offered at all: on an own message that still has its text. A file
    /// offer shows as its card; there is no text of it to edit.
    fn may_edit(&self) -> bool {
        self.view.own && self.view.deleted_at.is_none() && self.view.file.is_none()
    }

    /// The message for the app. It is remembered in `state`, so it can be handed out again
    /// when it changes, and its embedded images go to the cache. `allow_html` is the server's
    /// setting, needed for a message that may be edited.
    fn finish(
        self,
        me: &Me,
        history: &[wire::Candidate<'_>],
        allow_html: Option<bool>,
        reply_key: Option<String>,
        state: &SharedChat,
    ) -> ChatMessage {
        let source = match allow_html {
            Some(allow_html) if self.may_edit() => {
                Some(typed::edit_source(&self.view.body, allow_html))
            }
            _ => None,
        };
        let (edit, parts) = match source {
            Some(EditSource::Editable(parts)) => (
                EditOffer::Text {
                    text: parts.text.clone(),
                },
                Some(parts),
            ),
            Some(EditSource::Unsupported) => (EditOffer::Unsupported, None),
            Some(EditSource::Attachment) | None => (EditOffer::NotOffered, None),
        };
        let Self { view, parsed, text } = self;
        let chat = chat_id(&view.conversation);
        let mut content = parsed.content;
        let blocked = !view.own && me.blocks(view.sender_cert_hash.as_deref(), &view.sender_name);
        let mut mentions_me = false;
        if !view.own && !blocked {
            mentions_me = content::mark_mentions(&mut content, &me.mention_names(&chat));
            if let (Some(quote), Some(name)) = (&content.reply, &me.name) {
                mentions_me |= wire::replies_to_own(&view.id, quote, name, history);
            }
        }
        let sender_name = clean_name(&view.sender_name);
        let message = ChatMessage {
            quote: wire::capped(&sender_name, &wire::snippet(&text)),
            id: view.id.clone(),
            chat,
            sender_name,
            sender_session: view.sender_session,
            sender_cert_hash: view.sender_cert_hash.clone(),
            own: view.own,
            sent_at_ms: view.sent_at,
            blocked,
            mentions_me,
            content,
            edited_at_ms: view.edited_at,
            deleted: view.deleted_at.is_some(),
            edit,
            pending_change: view.pending.as_ref().map(pending_change),
            quote_keys: view.quote_keys.clone(),
            reply_key,
            dismissed_previews: view.dismissed_previews.clone(),
            file: view.file.as_ref().map(crate::files::file_card),
            reactions: reactions::reactions(&view.reactions),
            can_react: view.deleted_at.is_none() && view.id.parse::<i64>().is_ok(),
        };
        let mut state = lock(state);
        if message.deleted {
            // A deletion erases the pictures of the message too (FR-21.38).
            state.images.forget(&message.id);
        } else if !parsed.images.is_empty() {
            state.images.put(&message.id, parsed.images);
        }
        state.known.put(view, parts, message.quote.snippet.clone());
        message
    }
}

/// Messages of one chat for the app, oldest first; their embedded images go to the cache.
pub(crate) fn messages(
    engine: &Engine,
    views: Vec<ChatMessageView>,
    me: &Me,
    chat: &SharedChat,
) -> Vec<ChatMessage> {
    let drafts: Vec<Draft> = views.into_iter().map(Draft::new).collect();
    let allow_html = drafts
        .iter()
        .any(Draft::may_edit)
        .then(|| allow_html(engine, me.server, chat));
    let reply_keys = reply_keys(engine, me.server, &drafts);
    let texts: Vec<(String, bool, String, String)> = drafts
        .iter()
        .map(|d| {
            (
                d.view.id.clone(),
                d.view.own,
                d.view.sender_name.clone(),
                d.text.clone(),
            )
        })
        .collect();
    let history: Vec<wire::Candidate<'_>> = texts
        .iter()
        .map(|(id, own, sender_name, text)| wire::Candidate {
            id,
            own: *own,
            sender_name,
            text,
        })
        .collect();
    drafts
        .into_iter()
        .zip(reply_keys)
        .map(|(draft, reply_key)| draft.finish(me, &history, allow_html, reply_key, chat))
        .collect()
}

/// One message outside a page (a new one, an own one, the last of a conversation).
pub(crate) fn message(
    engine: &Engine,
    view: ChatMessageView,
    me: &Me,
    chat: &SharedChat,
) -> ChatMessage {
    let draft = Draft::new(view);
    let earlier: Vec<Draft> = if draft.quotes(me) {
        // Without the stored messages the name in the quote decides.
        engine
            .history_load(
                me.server,
                draft.view.conversation.clone(),
                None,
                REPLY_HISTORY,
            )
            .unwrap_or_default()
            .into_iter()
            .map(Draft::new)
            .collect()
    } else {
        Vec::new()
    };
    let history: Vec<wire::Candidate<'_>> = earlier.iter().map(Draft::candidate).collect();
    let allow_html = draft
        .may_edit()
        .then(|| allow_html(engine, me.server, chat));
    let reply_key = reply_keys(engine, me.server, std::slice::from_ref(&draft))
        .pop()
        .flatten();
    draft.finish(me, &history, allow_html, reply_key, chat)
}

/// The message `change` is about as it is now, for replacing the one the app holds; `None` for
/// a message the app never got. An edit never notifies and never counts as unread (FR-21.41).
pub(crate) fn changed(
    engine: &Engine,
    change: &MessageChange,
    me: &Me,
    chat: &SharedChat,
) -> Option<ChatMessage> {
    let view = lock(chat).known.changed(change)?;
    Some(message(engine, view, me, chat))
}

pub(crate) fn message_request(
    engine: &Engine,
    request: MessageRequestView,
    me: &Me,
    chat: &SharedChat,
) -> MessageRequest {
    MessageRequest {
        id: request.id,
        session: request.session,
        name: clean_name(&request.name),
        cert_hash: request.cert_hash,
        chat_request: request.chat_request,
        note: request.note.as_deref().map(content::clean_text),
        messages: request
            .messages
            .into_iter()
            .map(|view| message(engine, view, me, chat))
            .collect(),
        received_at_ms: request.received_at,
    }
}

pub(crate) fn message_requests(
    engine: &Engine,
    view: PmRequestsView,
    me: &Me,
    chat: &SharedChat,
) -> MessageRequests {
    MessageRequests {
        incoming: view
            .incoming
            .into_iter()
            .map(|request| message_request(engine, request, me, chat))
            .collect(),
        sent: view
            .sent
            .into_iter()
            .map(|sent| SentChatRequest {
                session: sent.session,
                name: clean_name(&sent.name),
                accepted: sent.accepted,
            })
            .collect(),
    }
}

/// The blocks of the identity the user is connected with (of every identity while not
/// connected), each with the person on the server it covers right now.
pub(crate) fn blocked_people(
    blocked: &[BlockedUser],
    connection: &Connection,
) -> Vec<BlockedPerson> {
    let own = connection.own_user();
    let own_hash = own.and_then(|user| user.cert_hash.as_deref());
    let session_of = |block: &BlockedUser| {
        let (server, own, own_hash) = (connection.server?, own?, own_hash?);
        connection
            .people()
            .find(|user| {
                user.session != own.session
                    && block.covers(own_hash, server, user.cert_hash.as_deref(), &user.name)
            })
            .map(|user| user.session)
    };
    blocked
        .iter()
        .filter(|block| own_hash.is_none_or(|own| block.own_cert_hash == own))
        .map(|block| BlockedPerson {
            id: block.id,
            name: clean_name(&block.name),
            server_label: clean_name(&block.server_label),
            blocked_at_ms: block.blocked_at,
            cert_hash: block.cert_hash.clone(),
            session: session_of(block),
        })
        .collect()
}

/// The notification for a new message, when it is worth one: a private message or a mention,
/// from someone else who is not blocked, in a chat that is not on screen. Messages held or
/// dropped by the private message rules never get here; the engine keeps them back.
fn notification(message: &ChatMessage, open: Option<&ChatId>) -> Option<ChatNotification> {
    if message.own || message.blocked || open == Some(&message.chat) {
        return None;
    }
    let kind = match message.chat {
        ChatId::Channel { .. } if message.mentions_me => NotificationKind::Mention,
        ChatId::Channel { .. } => return None,
        _ => NotificationKind::PrivateMessage,
    };
    Some(ChatNotification {
        chat: message.chat.clone(),
        kind,
        sender_name: message.sender_name.clone(),
        preview: content::plain_text(&message.content)
            .chars()
            .take(PREVIEW_CHARS)
            .collect(),
        message_id: message.id.clone(),
    })
}

/// A profile comment (sanitised HTML from the engine) in the safe content model, with its
/// embedded images. Profiles use the chat's model, so an app shows both the same way.
pub(crate) fn comment_content(html: &str) -> (MessageContent, Vec<(String, ImageData)>) {
    let parsed = content::parse(html);
    (parsed.content, parsed.images)
}

/// The image of an avatar `data:` address; `None` when it is no image the bridge passes on.
pub(crate) fn avatar_image(data_url: &str) -> Option<ImageData> {
    images::from_data_url(data_url).ok()
}

/// The comment the user typed as Mumble HTML: the text escaped, line breaks as `<br>`. Plain
/// text, not Markdown: the edit field shows the comment as plain text again, so what is saved
/// reads back unchanged.
pub(crate) fn comment_html(text: &str) -> String {
    text.trim()
        .lines()
        .map(|line| wire::escape_html(line.trim_end()))
        .collect::<Vec<_>>()
        .join("<br>")
}

/// Whether the chat has something to do with this engine event; only those are kept for it.
pub(crate) fn wants(event: &EngineEvent) -> bool {
    matches!(
        event,
        EngineEvent::ServerSynced(_)
            | EngineEvent::StateChanged(_)
            | EngineEvent::UserUpserted(_)
            | EngineEvent::MessageReceived(_)
            | EngineEvent::MessageChanged { .. }
            | EngineEvent::ReactionsChanged { .. }
            | EngineEvent::UnreadChanged(_)
            | EngineEvent::PmRequestsChanged(_)
            | EngineEvent::BlockedUsersChanged(_)
    )
}

fn renamed(chat: &SharedChat, own: Option<&UserView>) {
    let Some(own) = own else { return };
    let mut chat = lock(chat);
    match chat.own_name.replace(own.name.clone()) {
        Some(before) if before != own.name && !chat.earlier_names.contains(&before) => {
            chat.earlier_names.push(before);
        }
        _ => {}
    }
}

/// Applies an engine event of the connected server to the chat state and turns it into the
/// events for the app. Runs after the connection state took the event over.
pub(crate) async fn handle(
    engine: &Engine,
    connection: &SharedConnection,
    chat: &SharedChat,
    event: EngineEvent,
) -> Vec<BridgeEvent> {
    match event {
        EngineEvent::ServerSynced(snapshot) => {
            // Logged without detail: an error text could name a person.
            let blocked = engine.blocked_users().unwrap_or_else(|_| {
                tracing::warn!("reading the blocked people failed");
                Vec::new()
            });
            let muted = engine.servers().await.ok().is_some_and(|servers| {
                servers
                    .iter()
                    .any(|s| s.id == snapshot.server_id && s.group_mentions_muted)
            });
            let own_name = snapshot
                .users
                .iter()
                .find(|user| user.session == snapshot.self_session)
                .map(|user| user.name.clone());
            let mut state = lock(chat);
            state.unread = snapshot
                .unread
                .iter()
                .map(|unread| (chat_id(&unread.conversation), unread.count))
                .collect();
            state.own_name = own_name;
            state.earlier_names.clear();
            state.blocked = blocked;
            state.group_mentions_muted = muted;
            state.images.clear();
            state
                .unread_list()
                .into_iter()
                .map(|unread| BridgeEvent::ChatUnreadChanged {
                    chat: unread.chat,
                    count: unread.count,
                })
                .collect()
        }
        EngineEvent::StateChanged(ConnState::Disconnected { .. }) => {
            let mut state = lock(chat);
            let open = state.open.take();
            *state = ChatState::default();
            // What is on screen is the app's to say; it stays until the app changes it.
            state.open = open;
            Vec::new()
        }
        EngineEvent::UserUpserted(_) => {
            let own = lock(connection).own_user().cloned();
            renamed(chat, own.as_ref());
            Vec::new()
        }
        EngineEvent::MessageReceived(view) => {
            let Some(me) = Me::of(connection, chat) else {
                return Vec::new();
            };
            let message = message(engine, *view, &me, chat);
            let notification = notification(&message, lock(chat).open.as_ref());
            let mut events = vec![BridgeEvent::ChatMessageReceived { message }];
            events.extend(
                notification.map(|notification| BridgeEvent::ChatNotification { notification }),
            );
            events
        }
        EngineEvent::MessageChanged { change, .. } => {
            let Some(me) = Me::of(connection, chat) else {
                return Vec::new();
            };
            changed(engine, &change, &me, chat)
                .map(|message| BridgeEvent::ChatMessageChanged { message })
                .into_iter()
                .collect()
        }
        EngineEvent::ReactionsChanged {
            message_id,
            reactions,
            ..
        } => {
            // Remembered with the message, so a later edit of it keeps its chips.
            lock(chat).known.set_reactions(&message_id, &reactions);
            vec![BridgeEvent::ChatReactionsChanged {
                message_id,
                reactions: reactions::reactions(&reactions),
            }]
        }
        EngineEvent::UnreadChanged(unread) => {
            let id = chat_id(&unread.conversation);
            lock(chat).unread.insert(id.clone(), unread.count);
            vec![BridgeEvent::ChatUnreadChanged {
                chat: id,
                count: unread.count,
            }]
        }
        EngineEvent::PmRequestsChanged(view) => {
            let Some(me) = Me::of(connection, chat) else {
                return Vec::new();
            };
            vec![BridgeEvent::MessageRequestsChanged {
                requests: message_requests(engine, view, &me, chat),
            }]
        }
        EngineEvent::BlockedUsersChanged(blocked) => {
            let people = blocked_people(&blocked, &lock(connection));
            lock(chat).blocked = blocked;
            vec![BridgeEvent::BlockedPeopleChanged { people }]
        }
        _ => Vec::new(),
    }
}

#[cfg(test)]
mod live_tests;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_typed_comment_is_escaped_text_with_its_line_breaks() {
        assert_eq!(
            comment_html("  Playing <late> & loud  \nAsk me!\n"),
            "Playing &lt;late&gt; &amp; loud<br>Ask me!"
        );
        assert_eq!(comment_html("   \n "), "");
        // What is saved reads back as the same text.
        let html = comment_html("one\ntwo");
        assert_eq!(mumcord_engine::plain_text::plain_lines(&html), "one\ntwo");
    }

    fn message(chat: ChatId, mentions_me: bool) -> ChatMessage {
        let parsed = content::parse("hello <b>there</b>");
        ChatMessage {
            id: "7".into(),
            chat,
            sender_name: "Maya".into(),
            sender_session: Some(3),
            sender_cert_hash: None,
            own: false,
            sent_at_ms: 0,
            blocked: false,
            mentions_me,
            content: parsed.content,
            quote: wire::capped("Maya", "hello there"),
            edited_at_ms: None,
            deleted: false,
            edit: EditOffer::NotOffered,
            pending_change: None,
            quote_keys: Vec::new(),
            reply_key: None,
            dismissed_previews: Vec::new(),
            file: None,
            reactions: Vec::new(),
            can_react: true,
        }
    }

    fn private() -> ChatId {
        ChatId::Person {
            cert_hash: "ab".into(),
        }
    }

    #[test]
    fn a_private_message_notifies_unless_its_chat_is_open() {
        let note = notification(&message(private(), false), None).expect("notification");
        assert_eq!(note.kind, NotificationKind::PrivateMessage);
        assert_eq!(
            (note.sender_name.as_str(), note.preview.as_str()),
            ("Maya", "hello there")
        );
        assert_eq!(note.chat, private());
        let other = ChatId::Channel { channel_id: 1 };
        assert!(notification(&message(private(), false), Some(&other)).is_some());
        assert!(notification(&message(private(), false), Some(&private())).is_none());
    }

    #[test]
    fn a_channel_message_notifies_only_as_a_mention() {
        let channel = ChatId::Channel { channel_id: 4 };
        assert!(notification(&message(channel.clone(), false), None).is_none());
        let note = notification(&message(channel.clone(), true), None).expect("notification");
        assert_eq!(note.kind, NotificationKind::Mention);
        assert!(notification(&message(channel.clone(), true), Some(&channel)).is_none());
    }

    #[test]
    fn own_and_blocked_messages_never_notify() {
        let mut own = message(private(), true);
        own.own = true;
        assert!(notification(&own, None).is_none());
        let mut blocked = message(ChatId::Channel { channel_id: 4 }, true);
        blocked.blocked = true;
        assert!(notification(&blocked, None).is_none());
    }

    #[test]
    fn a_notification_shows_nothing_of_itself_in_debug_output() {
        let note = notification(&message(private(), false), None).expect("notification");
        let shown = format!("{note:?}");
        assert!(
            !shown.contains("Maya") && !shown.contains("hello"),
            "{shown}"
        );
    }

    const IMG: &str = "<img src=\"data:image/png;base64,iVBORw0KGgo=\">";

    fn me() -> Me {
        Me {
            server: 1,
            name: Some("Alex".into()),
            earlier_names: Vec::new(),
            channel: Some(4),
            cert_hash: Some("aa".into()),
            group_mentions_muted: false,
            blocked: Vec::new(),
        }
    }

    fn view(id: &str, own: bool, body: &str) -> ChatMessageView {
        ChatMessageView {
            id: id.into(),
            conversation: ConversationRef::Channel { channel_id: 4 },
            sender_name: if own { "Alex" } else { "Maya" }.into(),
            sender_cert_hash: Some(if own { "aa" } else { "bb" }.into()),
            sender_session: Some(if own { 1 } else { 3 }),
            own,
            sent_at: 1_000,
            body: body.into(),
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

    /// The message of `view` as the app gets it on a server that shows HTML.
    fn shown(view: ChatMessageView, state: &SharedChat) -> ChatMessage {
        Draft::new(view).finish(&me(), &[], Some(true), None, state)
    }

    fn change(id: &str, body: &str) -> MessageChange {
        MessageChange {
            message_id: id.into(),
            body: body.into(),
            edited_at: None,
            deleted_at: None,
            quote_keys: Vec::new(),
            pending: None,
            reported: None,
        }
    }

    #[test]
    fn a_shared_file_arrives_as_its_card_and_cannot_be_edited() {
        use mumcord_engine::files::card::{CardState, FileCardView};
        let state = SharedChat::default();
        let mut offer = view("9", true, "Alex shared a file: clip.mp4 (2 MB)");
        offer.file = Some(FileCardView {
            share_id: "0123456789abcdef0123456789abcdef".into(),
            name: "clip.mp4".into(),
            size: 2_000_000,
            mime: "video/mp4".into(),
            sha256: "c".repeat(64),
            expires: 10,
            sender_name: "Alex".into(),
            own: true,
            risky: false,
            state: CardState::Available,
            download_block: None,
            share: None,
        });
        let message = shown(offer, &state);
        let card = message.file.expect("file card");
        assert_eq!(card.name, "clip.mp4");
        assert_eq!(message.edit, EditOffer::NotOffered);
        assert!(shown(view("10", false, "hi"), &state).file.is_none());
    }

    #[test]
    fn edit_is_offered_on_own_messages_with_text_the_field_can_express() {
        let state = SharedChat::default();
        let own = shown(view("1", true, "the <strong>crahs</strong>"), &state);
        assert_eq!(
            own.edit,
            EditOffer::Text {
                text: "the **crahs**".into()
            }
        );
        assert!(!own.deleted && own.edited_at_ms.is_none() && own.pending_change.is_none());
        // Other people's messages offer nothing, whatever they hold.
        let other = shown(view("2", false, "the crahs"), &state);
        assert_eq!(other.edit, EditOffer::NotOffered);
        // Nothing but a picture: there is no text to edit.
        assert_eq!(
            shown(view("3", true, IMG), &state).edit,
            EditOffer::NotOffered
        );
        // HTML another program wrote can only be deleted.
        let foreign = shown(view("4", true, "<u>underlined</u>"), &state);
        assert_eq!(foreign.edit, EditOffer::Unsupported);
    }

    #[test]
    fn an_edited_message_replaces_the_one_the_app_holds() {
        let state = SharedChat::default();
        let before = shown(view("7", false, "the crahs"), &state);
        let edit = MessageChange {
            edited_at: Some(5_000),
            quote_keys: vec!["0a".repeat(16)],
            ..change("7", "the <em>crash</em>")
        };
        let edited = lock(&state).known.changed(&edit).expect("known message");
        let after = shown(edited, &state);
        assert_eq!(content::plain_text(&after.content), "the crash");
        assert_eq!(after.edited_at_ms, Some(5_000));
        assert_eq!(after.quote_keys, vec!["0a".repeat(16)]);
        assert_eq!(after.quote.snippet, "the crash");
        // Everything else is the message as it was.
        assert_eq!(
            (&after.id, &after.chat, &after.sender_name, after.sent_at_ms),
            (
                &before.id,
                &before.chat,
                &before.sender_name,
                before.sent_at_ms
            )
        );
        assert_eq!(after.sender_session, Some(3));
        // A second edit builds on the remembered message again.
        let again = lock(&state).known.changed(&change("7", "the crash!"));
        assert_eq!(
            content::plain_text(&shown(again.expect("still known"), &state).content),
            "the crash!"
        );
        // A message the app never got has nothing to replace.
        assert!(lock(&state).known.changed(&change("8", "x")).is_none());
    }

    #[test]
    fn reactions_come_with_the_message_and_stay_through_an_edit() {
        use mumcord_engine::react::{ReactionView, ReactorView};
        let state = SharedChat::default();
        let chip = |count| ReactionView {
            emoji: "👍".into(),
            count,
            own: false,
            reactors: vec![
                ReactorView {
                    name: "Maya".into(),
                    own: false,
                };
                count as usize
            ],
            reporters: Vec::new(),
        };
        let mut reacted = view("7", false, "the crahs");
        reacted.reactions = vec![chip(1)];
        let message = shown(reacted, &state);
        assert!(message.can_react);
        assert_eq!(message.reactions.len(), 1);
        assert_eq!(message.reactions[0].count, 1);
        // A newer state of the chips is remembered, so an edit afterwards keeps them.
        lock(&state).known.set_reactions("7", &[chip(2)]);
        let edited = lock(&state)
            .known
            .changed(&change("7", "the crash"))
            .expect("known message");
        assert_eq!(shown(edited, &state).reactions[0].count, 2);
        // Deleted, or shown but not stored: nothing to react to.
        let deleted = MessageChange {
            deleted_at: Some(9),
            ..change("7", "")
        };
        let gone = lock(&state).known.changed(&deleted).expect("known message");
        assert!(!shown(gone, &state).can_react);
        assert!(!shown(view("tmp-1", false, "hi"), &state).can_react);
    }

    #[test]
    fn a_deleted_message_is_the_placeholder_and_loses_its_pictures() {
        use base64::Engine as _;
        let mut png = Vec::new();
        image::DynamicImage::new_rgba8(2, 2)
            .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
            .expect("png");
        let png = base64::engine::general_purpose::STANDARD.encode(png);
        let state = SharedChat::default();
        let body = format!("a caption<br><img src=\"data:image/png;base64,{png}\">");
        let before = shown(view("9", true, &body), &state);
        let ContentBlock::Image {
            image: ImageRef::Embedded { image_id, .. },
        } = before.content.blocks.last().expect("the picture").clone()
        else {
            panic!("no picture: {:?}", before.content);
        };
        assert!(lock(&state).images.get("9", &image_id).is_some());
        let deletion = MessageChange {
            deleted_at: Some(6_000),
            ..change("9", "")
        };
        let deleted = lock(&state).known.changed(&deletion).expect("known");
        let after = shown(deleted, &state);
        assert!(after.deleted && after.content.blocks.is_empty());
        assert_eq!(after.edit, EditOffer::NotOffered);
        assert_eq!(after.quote.snippet, "");
        assert_eq!(
            (after.sender_name.as_str(), after.sent_at_ms),
            ("Alex", 1_000)
        );
        assert!(lock(&state).images.get("9", &image_id).is_none());
    }

    #[test]
    fn a_change_that_was_not_sent_yet_is_told() {
        let state = SharedChat::default();
        shown(view("5", true, "before"), &state);
        let waiting = MessageChange {
            pending: Some(PendingChangeView {
                kind: EnginePendingKind::Edit,
                state: EnginePendingState::Waiting,
                error: None,
            }),
            ..change("5", "after")
        };
        let pending = lock(&state).known.changed(&waiting).expect("known");
        let message = shown(pending, &state);
        assert_eq!(content::plain_text(&message.content), "after");
        assert_eq!(
            message.pending_change,
            Some(PendingChange {
                kind: PendingChangeKind::Edit,
                state: PendingChangeState::Waiting,
            })
        );
        // Not edited for other people yet.
        assert_eq!(message.edited_at_ms, None);
    }

    #[test]
    fn what_an_edit_keeps_is_remembered_without_the_text() {
        let state = SharedChat::default();
        let body = format!("{IMG}<br>a caption");
        shown(view("6", true, &body), &state);
        let state = lock(&state);
        let known = state.known.get("6").expect("known");
        let parts = known.parts.as_ref().expect("editable");
        assert_eq!(parts.text, "a caption");
        assert_eq!(parts.body_with("new"), format!("{IMG}<br>new"));
        assert_eq!(known.snippet, "a caption");
        // Other people's messages keep nothing to edit with.
        drop(state);
        let state = SharedChat::default();
        shown(view("2", false, "theirs"), &state);
        assert!(lock(&state).known.get("2").expect("known").parts.is_none());
    }

    #[test]
    fn names_are_one_clean_line() {
        assert_eq!(clean_name("Ma\u{202E}ya\n\u{200B}x"), "Mayax");
        assert_eq!(clean_name(&"n".repeat(500)).chars().count(), MAX_NAME_CHARS);
    }
}
