// SPDX-License-Identifier: AGPL-3.0-only

//! Events out: the engine's event stream, reduced to the bridge's events and delivered to the
//! app's listener from one bridge thread.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};

use mumcord_engine::store::BlockedUser;
use mumcord_engine::{
    Engine, EngineEvent, EventReceiver, ServerId, Snapshot, TaggedEvent, UserView,
};
use tokio::runtime::Handle;
use tokio::sync::{mpsc, oneshot};

use crate::activity::{ActivityLog, Removal};
use crate::camera_send::{self, OwnCamera};
use crate::chat::{
    self, BlockedPerson, ChatId, ChatMessage, ChatNotification, MessageRequests, NotificationKind,
    SharedChat,
};
use crate::content_filter::SharedFilter;
use crate::convert::{self, PersonFlags};
use crate::files::{self, FileCard, FileChip, SharedCopies};
use crate::server_info::{self, PersonConnection};
use crate::streams::{self, Stream, StreamParts};
use crate::themes::ThemeSettings;
use crate::types::{
    ActivityEntry, ActivityKind, AppSettings, AudioWanted, CertificatePrompt, Channel,
    ChannelPasswordState, ConnectionState, Identity, MobileSettings, Person, SavedServer,
    ServerState,
};

/// A change of the state. Apply it to the last [`BridgeSnapshot`](crate::BridgeSnapshot), or
/// fetch a new snapshot.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BridgeEvent {
    /// The server list after a server was added, edited, removed or moved.
    ServersChanged {
        servers: Vec<SavedServer>,
    },
    ConnectionChanged {
        state: ConnectionState,
    },
    /// Connecting waits until the app answers with
    /// [`MumcordEngine::answer_certificate_prompt`](crate::MumcordEngine::answer_certificate_prompt).
    CertificatePromptRequired {
        prompt: CertificatePrompt,
    },
    /// The server has sent all its channels and people.
    ServerSynced {
        server: ServerState,
    },
    /// Channels that were added or changed.
    ChannelsChanged {
        channels: Vec<Channel>,
    },
    ChannelRemoved {
        id: u32,
    },
    /// A person who joined, moved to another channel or changed, also in what only the user
    /// sees of them (talking, volume for me).
    PersonChanged {
        person: Person,
    },
    PersonRemoved {
        session: u32,
    },
    /// Joining a channel that needs a password moved on; `Required` asks the user for it
    /// ([`MumcordEngine::join_channel`](crate::MumcordEngine::join_channel) with the password).
    ChannelPasswordChanged {
        channel_id: u32,
        state: ChannelPasswordState,
    },
    /// The server refused something the user asked for; `detail` is the server's own text.
    ActionDenied {
        channel_id: Option<u32>,
        detail: String,
    },
    /// The engine needs other platform audio streams than before: open or close the microphone
    /// and the speaker accordingly.
    AudioWantedChanged {
        audio: AudioWanted,
    },
    /// The microphone level for a level meter, 0–100, after noise suppression and automatic
    /// gain. Sent while voice is running, at most 20 times a second and only when it changed.
    InputLevelChanged {
        percent: u8,
    },
    /// A new message arrived in a chat (not an own one: `send_message` returns that). Messages
    /// of a chat arrive in order.
    ChatMessageReceived {
        message: ChatMessage,
    },
    /// A message the app got was edited or deleted, by its author on any device or by the
    /// user: replace the message with the same id by this one, wherever it is shown. It never
    /// counts as a new message. Own changes arrive here too, besides the command's result.
    ChatMessageChanged {
        message: ChatMessage,
    },
    /// The reaction chips of a message changed, by anyone, the user's own reactions included:
    /// replace [`ChatMessage::reactions`] of the message with this id. Never a notification
    /// and never unread (FR-27.59).
    ChatReactionsChanged {
        message_id: String,
        reactions: Vec<crate::Reaction>,
    },
    /// The unread count of a chat changed. The sums are the badges of the Chat tab (channels)
    /// and the Messages tab (people).
    ChatUnreadChanged {
        chat: ChatId,
        count: u32,
    },
    /// A message worth a system notification. Sent after its `ChatMessageReceived`.
    ChatNotification {
        notification: ChatNotification,
    },
    /// The message requests changed.
    MessageRequestsChanged {
        requests: MessageRequests,
    },
    /// The list of blocked people changed.
    BlockedPeopleChanged {
        people: Vec<BlockedPerson>,
    },
    /// The identities after one was created, imported, renamed, deleted or made the default.
    IdentitiesChanged {
        identities: Vec<Identity>,
    },
    /// The whisper the user held ended without `stop_whisper`: the person it went to left the
    /// server, or the connection ended. Talking goes to the user's own channel again; the
    /// whisper bar closes.
    WhisperEnded,
    /// The phone settings after `set_mobile_settings` or `set_talk_mode`.
    MobileSettingsChanged {
        settings: MobileSettings,
    },
    /// The comment or the avatar of a person may have changed: fetch it again with
    /// [`MumcordEngine::person_profile`](crate::MumcordEngine::person_profile) where it is shown.
    /// Can arrive more than once for one change.
    ProfileChanged {
        session: u32,
    },
    /// A new entry of the activity log; the log keeps the last 200 of the connection.
    ActivityAdded {
        entry: ActivityEntry,
    },
    /// The settings after `set_app_settings`.
    AppSettingsChanged {
        settings: AppSettings,
    },
    /// The themes after a theme command: appearance mode, app theme, the user's own themes or a
    /// server's theme changed.
    ThemesChanged {
        settings: ThemeSettings,
    },
    /// The streams in the user's channel after one started or stopped, a watch changed state or
    /// a path changed; the full list ([`crate::streams`]).
    StreamsChanged {
        streams: Vec<Stream>,
    },
    /// Watching a stream needs the user's answer whether direct connections between clients
    /// are allowed (they reveal the user's IP address to the other person). Answer with
    /// [`MumcordEngine::answer_direct_connections`](crate::MumcordEngine::answer_direct_connections);
    /// the watch waits for it. Asked once, the answer is kept.
    DirectConnectionsQuestion,
    /// The user's own camera changed: preview, starting, shared, off, or a problem.
    OwnCameraChanged {
        camera: OwnCamera,
    },
    /// What the server info shows may have changed (the relay): read it again with
    /// [`MumcordEngine::server_info`](crate::MumcordEngine::server_info) where it is shown.
    ServerInfoChanged,
    /// The server answered with the connection figures of a person watched with
    /// [`MumcordEngine::watch_person_connection`](crate::MumcordEngine::watch_person_connection).
    PersonConnectionChanged {
        info: PersonConnection,
    },
    /// A file card of the channel chat changed: download progress, the sender came or went,
    /// an own share's downloads. Replace the card with the same `share_id`.
    FileCardChanged {
        card: FileCard,
    },
    /// A chip of the message field changed: "Checking…", failed, or sent (then it leaves).
    FileChipChanged {
        chip: FileChip,
    },
    /// The voice settings changed without a command of the app: the server's highest bitrate,
    /// the channel profile in effect (the user moved, or a profile was saved) or the profiles
    /// of the channels. Read them again with
    /// [`MumcordEngine::voice_settings`](crate::MumcordEngine::voice_settings) where they are
    /// shown.
    VoiceSettingsChanged,
    /// The content filter changed ([`MumcordEngine::set_content_filter`](crate::MumcordEngine::set_content_filter)),
    /// or the shown language changed its lists while it is on. `people` and `activity` replace
    /// the people of the connection and its activity log, shown with the new filter. Read again
    /// what is shown of chats, conversations, message requests, link previews and profiles.
    ContentFilterChanged {
        settings: crate::ContentFilterSettings,
        people: Vec<Person>,
        activity: Vec<ActivityEntry>,
    },
}

/// Receives the events; implemented by the app (Kotlin, Swift). Called on one bridge thread, in
/// order, never on an audio thread. It should return quickly, as the next event waits for it.
#[uniffi::export(with_foreign)]
pub trait EngineListener: Send + Sync {
    fn on_event(&self, event: BridgeEvent);
}

/// What the bridge itself keeps about the one connection it allows.
pub(crate) struct Connection {
    /// The server of the current connection, from `connect` until it has ended.
    pub(crate) server: Option<ServerId>,
    pub(crate) state: ConnectionState,
    pub(crate) certificate_prompt: Option<CertificatePrompt>,
    /// Known once the server is synced.
    self_session: Option<u32>,
    /// The people as the engine last reported them. The engine reports talking, screen shares
    /// and cameras apart from the people, so a change there is sent as the whole person again.
    people: HashMap<u32, UserView>,
    talking: HashSet<u32>,
    streaming: HashSet<u32>,
    camera: HashSet<u32>,
    /// The engine's voice runs on this connection.
    voice: bool,
    /// As last reported to the app.
    pub(crate) audio: AudioWanted,
    /// As last reported to the app.
    input_level: u8,
    /// The people the user blocked, with every identity; read when the connection starts.
    pub(crate) blocked: Vec<BlockedUser>,
    /// Channel names by id, for the activity log.
    channel_names: HashMap<u32, String>,
    pub(crate) activity: ActivityLog,
    /// Whether the address the server reported for a person to `ban_target` is IPv6.
    pub(crate) ban_addresses_v6: HashMap<u32, bool>,
    /// The direct connection question is waiting for the user's answer.
    pub(crate) direct_question: bool,
}

impl Default for Connection {
    fn default() -> Self {
        Self {
            server: None,
            state: ConnectionState::Disconnected { error: None },
            certificate_prompt: None,
            self_session: None,
            people: HashMap::new(),
            talking: HashSet::new(),
            streaming: HashSet::new(),
            camera: HashSet::new(),
            voice: false,
            audio: AudioWanted::default(),
            input_level: 0,
            blocked: Vec::new(),
            channel_names: HashMap::new(),
            activity: ActivityLog::default(),
            ban_addresses_v6: HashMap::new(),
            direct_question: false,
        }
    }
}

impl Connection {
    /// A connection to `server` that is about to start.
    pub(crate) fn to(server: ServerId, blocked: Vec<BlockedUser>) -> Self {
        Self {
            server: Some(server),
            blocked,
            ..Self::default()
        }
    }

    fn person(&self, user: &UserView) -> Person {
        let session = user.session;
        convert::person(
            user,
            PersonFlags {
                is_self: self.self_session == Some(session),
                talking: self.talking.contains(&session),
                streaming: self.streaming.contains(&session),
                camera: self.camera.contains(&session),
                blocked: self.is_blocked(user),
            },
        )
    }

    /// Whether a block of the identity the user is connected with covers this person: the rule
    /// of the engine, which mutes and filters by it.
    fn is_blocked(&self, user: &UserView) -> bool {
        let (Some(server), Some(own)) = (self.server, self.own_user()) else {
            return false;
        };
        let Some(own_hash) = own.cert_hash.as_deref() else {
            return false;
        };
        user.session != own.session
            && self
                .blocked
                .iter()
                .any(|block| block.covers(own_hash, server, user.cert_hash.as_deref(), &user.name))
    }

    fn blocked_sessions(&self) -> HashSet<u32> {
        self.people
            .values()
            .filter(|user| self.is_blocked(user))
            .map(|user| user.session)
            .collect()
    }

    /// The user themself, once the server is synced.
    pub(crate) fn own_user(&self) -> Option<&UserView> {
        self.self_session.and_then(|own| self.people.get(&own))
    }

    pub(crate) fn people(&self) -> impl Iterator<Item = &UserView> {
        self.people.values()
    }

    /// The session of the person with this certificate, when they are on the server.
    pub(crate) fn session_of(&self, cert_hash: &str) -> Option<u32> {
        self.people
            .values()
            .find(|user| user.cert_hash.as_deref() == Some(cert_hash))
            .map(|user| user.session)
    }

    /// The platform audio streams the engine needs in the current state.
    fn audio_wanted(&self) -> AudioWanted {
        let own = self.self_session.and_then(|own| self.people.get(&own));
        AudioWanted {
            capture: self.voice && own.is_some_and(convert::may_send),
            playback: self.voice,
        }
    }

    /// The events for what the last engine event changed about the audio: the streams wanted,
    /// and a level meter that goes back to zero when voice ends.
    fn audio_changes(&mut self) -> Vec<BridgeEvent> {
        let mut events = Vec::new();
        let audio = self.audio_wanted();
        if audio != self.audio {
            self.audio = audio;
            events.push(BridgeEvent::AudioWantedChanged { audio });
        }
        if !self.voice && self.input_level != 0 {
            self.input_level = 0;
            events.push(BridgeEvent::InputLevelChanged { percent: 0 });
        }
        events
    }

    /// Takes over the engine's full state of the server.
    pub(crate) fn server_state(&mut self, snapshot: Snapshot) -> ServerState {
        self.self_session = Some(snapshot.self_session);
        self.people = snapshot.users.into_iter().map(|u| (u.session, u)).collect();
        self.channel_names = snapshot
            .channels
            .iter()
            .map(|channel| (channel.id, channel.name.clone()))
            .collect();
        let people = self.people_now();
        ServerState {
            self_session: snapshot.self_session,
            channels: snapshot
                .channels
                .into_iter()
                .map(convert::channel)
                .collect(),
            people,
        }
    }

    /// The people of the server as last reported, by session.
    pub(crate) fn people_now(&self) -> Vec<Person> {
        let mut people: Vec<Person> = self.people.values().map(|u| self.person(u)).collect();
        people.sort_unstable_by_key(|person| person.session);
        people
    }

    /// The user's own session, once the server is synced.
    pub(crate) fn self_session(&self) -> Option<u32> {
        self.self_session
    }

    /// Whether the server's first sync is done: only changes after it are activity.
    pub(crate) fn synced(&self) -> bool {
        self.self_session.is_some()
    }

    /// Adds an activity entry about `user` and returns its event; none for a bot.
    fn activity(
        &mut self,
        kind: ActivityKind,
        user: &UserView,
        channel: Option<u32>,
    ) -> Option<BridgeEvent> {
        self.entry(kind, user, channel, Removal::default())
    }

    /// Adds the entry of `user` leaving the server. Like the desktop, a removal is a kick or a
    /// ban when the server names who did it or says it is a ban; the actor's name is the one
    /// the bridge knows, `None` for a session it does not know.
    fn removal_activity(
        &mut self,
        user: &UserView,
        actor: Option<u32>,
        reason: Option<String>,
        ban: bool,
    ) -> Option<BridgeEvent> {
        let kind = match (actor, ban) {
            (_, true) => ActivityKind::Banned,
            (Some(_), false) => ActivityKind::Kicked,
            (None, false) => return self.activity(ActivityKind::Left, user, None),
        };
        let removal = Removal {
            actor_name: actor
                .and_then(|actor| self.people.get(&actor))
                .map(|actor| actor.name.clone()),
            reason: reason.filter(|reason| !reason.trim().is_empty()),
        };
        self.entry(kind, user, None, removal)
    }

    fn entry(
        &mut self,
        kind: ActivityKind,
        user: &UserView,
        channel: Option<u32>,
        removal: Removal,
    ) -> Option<BridgeEvent> {
        // Bots make no entries, as on the desktop (desktop 0.7.2, FR-5.137).
        if user.mumcord_bot.is_some() {
            return None;
        }
        let is_self = self.self_session == Some(user.session);
        let channel = channel.map(|id| (id, self.channel_names.get(&id).cloned()));
        Some(BridgeEvent::ActivityAdded {
            entry: self.activity.add(kind, user, is_self, channel, removal),
        })
    }

    /// The activity of the streams that started (`true`) or stopped between `before` and
    /// `after`.
    fn stream_activity(&mut self, before: &HashSet<u32>, after: &HashSet<u32>) -> Vec<BridgeEvent> {
        if !self.synced() {
            return Vec::new();
        }
        let mut changes: Vec<(u32, bool)> = after
            .difference(before)
            .map(|&session| (session, true))
            .chain(before.difference(after).map(|&session| (session, false)))
            .collect();
        changes.sort_unstable();
        changes
            .into_iter()
            .filter_map(|(session, started)| {
                let user = self.people.get(&session)?.clone();
                if started {
                    self.activity(ActivityKind::StreamStarted, &user, Some(user.channel_id))
                } else {
                    self.activity(ActivityKind::StreamStopped, &user, None)
                }
            })
            .collect()
    }

    /// The people whose flag changed between `before` and `after`, as events.
    fn changed_people(&self, before: &HashSet<u32>, after: &HashSet<u32>) -> Vec<BridgeEvent> {
        let mut sessions: Vec<u32> = before.symmetric_difference(after).copied().collect();
        sessions.sort_unstable();
        sessions
            .into_iter()
            .filter_map(|session| self.people.get(&session))
            .map(|user| BridgeEvent::PersonChanged {
                person: self.person(user),
            })
            .collect()
    }
}

pub(crate) type SharedConnection = Arc<Mutex<Connection>>;

pub(crate) fn lock<T>(shared: &Mutex<T>) -> MutexGuard<'_, T> {
    // The guarded data stays consistent even if a holder panicked: every update is one step.
    shared
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner)
}

/// Applies an engine event to the bridge's connection state and turns it into the events for
/// the app. Nothing for events of another server and for events the bridge does not offer yet.
pub(crate) fn translate(
    connection: &SharedConnection,
    (server, event): TaggedEvent,
) -> Vec<BridgeEvent> {
    let mut connection = lock(connection);
    if connection.server.is_none() {
        return Vec::new();
    }
    // Talking and the microphone level belong to the voice pipeline, which the engine does not
    // always name a server for; with one connection at a time it can only be this one. The
    // voice server is named by its own event. The block list belongs to the identity.
    let unnamed = matches!(
        event,
        EngineEvent::TalkStateChanged { .. }
            | EngineEvent::MicLevel(_)
            | EngineEvent::VoiceServerChanged(_)
            | EngineEvent::BlockedUsersChanged(_)
            // Chips belong to the message field, not to a server.
            | EngineEvent::FileChipChanged(_)
            // The voice pipeline's maximum and profile belong to the one connection.
            | EngineEvent::BitrateMaxChanged(_)
            | EngineEvent::ActiveAudioProfileChanged(_)
    );
    if server != connection.server && !unnamed {
        return Vec::new();
    }
    let mut events = apply(&mut connection, event);
    events.extend(connection.audio_changes());
    events
}

fn apply(connection: &mut Connection, event: EngineEvent) -> Vec<BridgeEvent> {
    let one = |event| vec![event];
    match event {
        EngineEvent::VoiceServerChanged(voice) => {
            connection.voice = voice.is_some() && voice == connection.server;
            Vec::new()
        }
        EngineEvent::MicLevel(level) => {
            // Rounded to whole percent, so a steady level is not sent again and again.
            let percent = (level.clamp(0.0, 1.0) * 100.0).round() as u8;
            if !connection.voice || percent == connection.input_level {
                return Vec::new();
            }
            connection.input_level = percent;
            one(BridgeEvent::InputLevelChanged { percent })
        }
        EngineEvent::StateChanged(state) => {
            let state = convert::connection_state(state);
            if !matches!(state, ConnectionState::Connecting) {
                connection.certificate_prompt = None;
            }
            if matches!(state, ConnectionState::Disconnected { .. }) {
                // What was reported about the audio is kept, so its end is reported too.
                *connection = Connection {
                    audio: connection.audio,
                    input_level: connection.input_level,
                    ..Connection::default()
                };
            }
            connection.state = state.clone();
            one(BridgeEvent::ConnectionChanged { state })
        }
        EngineEvent::CertTrustRequired {
            fingerprint,
            previous_fingerprint,
            ..
        } => {
            let prompt = convert::certificate_prompt(fingerprint, previous_fingerprint);
            connection.certificate_prompt = Some(prompt.clone());
            one(BridgeEvent::CertificatePromptRequired { prompt })
        }
        EngineEvent::ServerSynced(snapshot) => {
            // A sync after a reconnect starts the log again, as on the desktop.
            connection.activity = ActivityLog::default();
            let server = connection.server_state(*snapshot);
            let mut events = vec![BridgeEvent::ServerSynced { server }];
            if let Some(own) = connection.own_user().cloned() {
                events.extend(connection.activity(ActivityKind::Connected, &own, None));
            }
            events
        }
        EngineEvent::ChannelUpserted(channel) => {
            connection
                .channel_names
                .insert(channel.id, channel.name.clone());
            one(BridgeEvent::ChannelsChanged {
                channels: vec![convert::channel(channel)],
            })
        }
        EngineEvent::ChannelsUpserted(channels) => {
            for channel in &channels {
                connection
                    .channel_names
                    .insert(channel.id, channel.name.clone());
            }
            one(BridgeEvent::ChannelsChanged {
                channels: channels.into_iter().map(convert::channel).collect(),
            })
        }
        EngineEvent::ChannelRemoved(id) => {
            connection.channel_names.remove(&id);
            one(BridgeEvent::ChannelRemoved { id })
        }
        EngineEvent::UserUpserted(user) => {
            let person = connection.person(&user);
            let before = connection.people.insert(user.session, user.clone());
            let mut events = vec![BridgeEvent::PersonChanged { person }];
            // The engine tells a changed avatar and a changed comment by their hashes.
            if before.as_ref().is_some_and(|before| {
                before.avatar_hash != user.avatar_hash
                    || before.has_avatar != user.has_avatar
                    || before.comment_hash != user.comment_hash
            }) {
                events.push(BridgeEvent::ProfileChanged {
                    session: user.session,
                });
            }
            if connection.synced() {
                let channel = Some(user.channel_id);
                match before {
                    None => {
                        events.extend(connection.activity(ActivityKind::Joined, &user, channel))
                    }
                    Some(before) if before.channel_id != user.channel_id => {
                        events.extend(connection.activity(ActivityKind::Moved, &user, channel));
                    }
                    Some(_) => {}
                }
            }
            events
        }
        EngineEvent::UserRemoved {
            session,
            actor,
            reason,
            ban,
        } => {
            let gone = connection.people.remove(&session);
            connection.talking.remove(&session);
            connection.streaming.remove(&session);
            connection.camera.remove(&session);
            connection.ban_addresses_v6.remove(&session);
            let mut events = vec![BridgeEvent::PersonRemoved { session }];
            if let Some(gone) = gone.filter(|_| connection.synced()) {
                events.extend(connection.removal_activity(&gone, actor, reason, ban));
            }
            events
        }
        EngineEvent::TalkStateChanged { session, talking } => {
            let changed = if talking {
                connection.talking.insert(session)
            } else {
                connection.talking.remove(&session)
            };
            match connection.people.get(&session) {
                Some(user) if changed => one(BridgeEvent::PersonChanged {
                    person: connection.person(user),
                }),
                _ => Vec::new(),
            }
        }
        EngineEvent::ScreenSharesChanged(shares) => {
            let after = shares.iter().map(|share| share.session).collect();
            let before = std::mem::replace(&mut connection.streaming, after);
            let after = connection.streaming.clone();
            let mut events = connection.changed_people(&before, &after);
            events.extend(connection.stream_activity(&before, &after));
            events
        }
        EngineEvent::CameraRoomChanged(room) => {
            let after = room.tiles.iter().map(|tile| tile.sharer).collect();
            let before = std::mem::replace(&mut connection.camera, after);
            connection.changed_people(&before, &connection.camera)
        }
        EngineEvent::ChannelPassword { channel_id, state } => {
            one(BridgeEvent::ChannelPasswordChanged {
                channel_id,
                state: convert::channel_password_state(state),
            })
        }
        EngineEvent::BlockedUsersChanged(blocked) => {
            let before = connection.blocked_sessions();
            connection.blocked = blocked;
            connection.changed_people(&before, &connection.blocked_sessions())
        }
        EngineEvent::CameraChanged(view) => one(BridgeEvent::OwnCameraChanged {
            camera: camera_send::own_camera(&view),
        }),
        EngineEvent::UserStatsChanged(view) => one(BridgeEvent::PersonConnectionChanged {
            info: server_info::person_connection(&view, connection.people.get(&view.session)),
        }),
        EngineEvent::RelayChanged(_) => one(BridgeEvent::ServerInfoChanged),
        // The engine has already switched the voice target back.
        EngineEvent::WhisperEnded => one(BridgeEvent::WhisperEnded),
        EngineEvent::FileCardChanged(card) => one(BridgeEvent::FileCardChanged {
            card: files::file_card(&card),
        }),
        EngineEvent::FileChipChanged(chip) => one(BridgeEvent::FileChipChanged {
            chip: files::file_chip(&chip),
        }),
        EngineEvent::BitrateMaxChanged(_)
        | EngineEvent::ActiveAudioProfileChanged(_)
        | EngineEvent::ChannelAudioProfilesChanged(_) => one(BridgeEvent::VoiceSettingsChanged),
        EngineEvent::DirectConsentRequired => {
            connection.direct_question = true;
            one(BridgeEvent::DirectConnectionsQuestion)
        }
        // A refusal the engine marks as handled is told through its own event (the channel
        // password).
        EngineEvent::ServerDenied {
            error,
            channel_id,
            handled: false,
            ..
        } => one(BridgeEvent::ActionDenied {
            channel_id,
            detail: error.message,
        }),
        _ => Vec::new(),
    }
}

/// Whether the event may go to the app: a system notification only while its kind is
/// switched on in the settings.
fn notifies(settings: &AppSettings, event: &BridgeEvent) -> bool {
    match event {
        BridgeEvent::ChatNotification { notification } => match notification.kind {
            NotificationKind::PrivateMessage => settings.notify_private_messages,
            NotificationKind::Mention => settings.notify_mentions,
        },
        _ => true,
    }
}

/// What the event thread works on.
pub(crate) struct PumpState {
    pub(crate) engine: Engine,
    pub(crate) connection: SharedConnection,
    pub(crate) chat: SharedChat,
    /// The notification switches of the app settings.
    pub(crate) app: Arc<Mutex<AppSettings>>,
    pub(crate) streams: StreamParts,
    /// The copies of shared files, deleted when their share ends.
    pub(crate) copies: SharedCopies,
    /// Masks every event on its way to the app.
    pub(crate) filter: SharedFilter,
}

/// Hands the events to the app as the content filter shows them.
struct Masking {
    listener: Arc<dyn EngineListener>,
    filter: SharedFilter,
}

impl Masking {
    fn on_event(&self, event: BridgeEvent) {
        self.listener.on_event(self.filter.mask(event));
    }
}

/// Starts the bridge thread that delivers events to `listener` until `stop` is dropped or the
/// engine is gone: the engine's events and the bridge's `own` ones (the server list).
pub(crate) fn spawn_pump(
    runtime: Handle,
    mut events: EventReceiver,
    mut own: mpsc::UnboundedReceiver<BridgeEvent>,
    state: PumpState,
    listener: Arc<dyn EngineListener>,
    mut stop: oneshot::Receiver<()>,
) -> std::io::Result<()> {
    std::thread::Builder::new()
        .name("mumcord-bridge-events".into())
        .spawn(move || {
            let PumpState {
                engine,
                connection,
                chat,
                app,
                streams: stream_parts,
                copies,
                filter,
            } = state;
            let listener = Masking { listener, filter };
            // Only waits on channels, so it keeps working while the runtime shuts down.
            runtime.block_on(async {
                loop {
                    tokio::select! {
                        _ = &mut stop => break,
                        event = events.recv_tagged() => {
                            let Some(event) = event else { break };
                            // A share also ends after its connection did, so this looks at
                            // every server's events.
                            files::observe(&copies, &event.1);
                            // The block list belongs to the identity, not to a server: the engine
                            // names none for it.
                            let of_connection = event.0 == lock(&connection).server
                                || matches!(event.1, EngineEvent::BlockedUsersChanged(_));
                            let for_chat = (of_connection && chat::wants(&event.1))
                                .then(|| event.1.clone());
                            let for_streams = of_connection && streams::affected_by(&event.1);
                            for event in translate(&connection, event) {
                                listener.on_event(event);
                            }
                            if let Some(event) = for_streams.then(|| stream_parts.refresh()).flatten() {
                                listener.on_event(event);
                            }
                            if let Some(event) = for_chat {
                                for event in chat::handle(&engine, &connection, &chat, event).await {
                                    if notifies(&lock(&app), &event) {
                                        listener.on_event(event);
                                    }
                                }
                            }
                        }
                        // The sender lives as long as the engine object, which also holds `stop`.
                        Some(event) = own.recv() => listener.on_event(event),
                        () = stream_parts.changed.notified() => {
                            if let Some(event) = stream_parts.refresh() {
                                listener.on_event(event);
                            }
                        }
                    }
                }
            });
        })
        .map(drop)
}

#[cfg(test)]
mod tests {
    use mumcord_engine::camera::{CameraRoomView, CameraTile, TileQuality, TileState};
    use mumcord_engine::{ConnState, DenialKind, EngineError, ErrorKind};

    use super::*;

    fn connected_to(server: ServerId) -> SharedConnection {
        Arc::new(Mutex::new(Connection::to(server, Vec::new())))
    }

    fn prompt_event(server_id: ServerId) -> EngineEvent {
        EngineEvent::CertTrustRequired {
            server_id,
            fingerprint: "AA:BB".into(),
            previous_fingerprint: Some("CC:DD".into()),
        }
    }

    fn user(session: u32) -> UserView {
        UserView {
            session,
            channel_id: 1,
            name: format!("user{session}"),
            cert_hash: None,
            registered: false,
            self_mute: false,
            self_deaf: false,
            server_mute: false,
            server_deaf: false,
            suppressed: false,
            priority_speaker: false,
            recording: false,
            listening_channel_ids: Vec::new(),
            has_avatar: false,
            avatar_hash: None,
            has_comment: false,
            comment_hash: None,
            volume: 100,
            local_mute: false,
            share_volume: 100,
            mumcord_features: None,
            mumcord_bot: None,
        }
    }

    fn devices() -> mumcord_engine::AudioDeviceList {
        mumcord_engine::AudioDeviceList {
            inputs: Vec::new(),
            outputs: Vec::new(),
        }
    }

    /// A synced connection to server 1 with the user as session 5, in the state `own`.
    fn synced(own: UserView) -> SharedConnection {
        let connection = connected_to(1);
        {
            let mut connection = lock(&connection);
            connection.self_session = Some(own.session);
            connection.people.insert(own.session, own);
        }
        connection
    }

    fn wanted(capture: bool, playback: bool) -> BridgeEvent {
        BridgeEvent::AudioWantedChanged {
            audio: AudioWanted { capture, playback },
        }
    }

    #[test]
    fn audio_is_wanted_while_voice_runs_on_the_connection() {
        let connection = synced(user(5));
        let voice = |server| (None, EngineEvent::VoiceServerChanged(server));
        assert_eq!(translate(&connection, voice(Some(2))), []);
        assert_eq!(translate(&connection, voice(Some(1))), [wanted(true, true)]);
        assert_eq!(translate(&connection, voice(Some(1))), []);
        assert_eq!(translate(&connection, voice(None)), [wanted(false, false)]);
    }

    #[test]
    fn the_microphone_is_wanted_only_while_the_user_may_be_heard() {
        let connection = synced(user(5));
        translate(
            &connection,
            (None, EngineEvent::VoiceServerChanged(Some(1))),
        );
        let change = |change: fn(&mut UserView)| {
            let mut own = user(5);
            change(&mut own);
            let events = translate(&connection, (Some(1), EngineEvent::UserUpserted(own)));
            events[1..].to_vec()
        };
        assert_eq!(change(|own| own.self_mute = true), [wanted(false, true)]);
        assert_eq!(change(|own| own.self_deaf = true), []);
        assert_eq!(change(|_| {}), [wanted(true, true)]);
        assert_eq!(change(|own| own.suppressed = true), [wanted(false, true)]);
        assert_eq!(change(|own| own.server_mute = true), []);
        // Somebody else muting themselves changes nothing.
        let mut other = user(6);
        other.self_mute = true;
        let events = translate(&connection, (Some(1), EngineEvent::UserUpserted(other)));
        assert!(
            !events
                .iter()
                .any(|event| matches!(event, BridgeEvent::AudioWantedChanged { .. })),
            "{events:?}"
        );
    }

    #[test]
    fn the_microphone_waits_for_the_server_state() {
        let connection = connected_to(1);
        assert_eq!(
            translate(
                &connection,
                (None, EngineEvent::VoiceServerChanged(Some(1)))
            ),
            [wanted(false, true)]
        );
    }

    #[test]
    fn a_disconnect_ends_the_audio_and_the_level() {
        let connection = synced(user(5));
        translate(
            &connection,
            (None, EngineEvent::VoiceServerChanged(Some(1))),
        );
        translate(&connection, (None, EngineEvent::MicLevel(0.4)));
        let ended = EngineEvent::StateChanged(ConnState::Disconnected { error: None });
        assert_eq!(
            translate(&connection, (Some(1), ended))[1..],
            [
                wanted(false, false),
                BridgeEvent::InputLevelChanged { percent: 0 }
            ]
        );
        assert_eq!(lock(&connection).audio, AudioWanted::default());
    }

    #[test]
    fn the_input_level_is_sent_while_voice_runs_and_only_when_it_changed() {
        let connection = synced(user(5));
        let level = |level| translate(&connection, (None, EngineEvent::MicLevel(level)));
        assert_eq!(level(0.5), []);
        translate(
            &connection,
            (None, EngineEvent::VoiceServerChanged(Some(1))),
        );
        assert_eq!(level(0.5), [BridgeEvent::InputLevelChanged { percent: 50 }]);
        assert_eq!(level(0.501), []);
        assert_eq!(
            level(2.0),
            [BridgeEvent::InputLevelChanged { percent: 100 }]
        );
        assert_eq!(
            translate(&connection, (None, EngineEvent::VoiceServerChanged(None))),
            [
                wanted(false, false),
                BridgeEvent::InputLevelChanged { percent: 0 }
            ]
        );
    }

    /// The single person event `event` leads to, next to its activity entry.
    fn person_of(connection: &SharedConnection, event: EngineEvent) -> Person {
        let mut events = translate(connection, (Some(1), event));
        events.retain(|event| !matches!(event, BridgeEvent::ActivityAdded { .. }));
        match events.as_slice() {
            [BridgeEvent::PersonChanged { person }] => person.clone(),
            other => panic!("unexpected events {other:?}"),
        }
    }

    fn cameras(sharers: &[u32]) -> EngineEvent {
        EngineEvent::CameraRoomChanged(CameraRoomView {
            server_id: 1,
            open: false,
            videos_hidden: false,
            tiles: sharers
                .iter()
                .map(|&sharer| CameraTile {
                    sharer,
                    state: TileState::Announced,
                    hidden: false,
                    quality: TileQuality::Auto,
                    data_saver: false,
                    fps_badge: None,
                    paused: false,
                })
                .collect(),
        })
    }

    #[test]
    fn events_of_other_servers_and_app_wide_events_are_dropped() {
        let connection = connected_to(1);
        assert_eq!(translate(&connection, (Some(2), prompt_event(2))), []);
        assert_eq!(
            translate(
                &connection,
                (None, EngineEvent::AudioDevicesChanged(devices()))
            ),
            []
        );
        assert_eq!(lock(&connection).certificate_prompt, None);
    }

    #[test]
    fn events_the_bridge_does_not_offer_yet_are_dropped() {
        let connection = connected_to(1);
        assert_eq!(
            translate(
                &connection,
                (Some(1), EngineEvent::AudioDevicesChanged(devices()))
            ),
            []
        );
    }

    #[test]
    fn a_certificate_prompt_is_kept_until_the_connection_moves_on() {
        let connection = connected_to(1);
        let prompt = CertificatePrompt {
            fingerprint: "AA:BB".into(),
            previous_fingerprint: Some("CC:DD".into()),
        };
        assert_eq!(
            translate(&connection, (Some(1), prompt_event(1))),
            [BridgeEvent::CertificatePromptRequired {
                prompt: prompt.clone()
            }]
        );
        assert_eq!(lock(&connection).certificate_prompt, Some(prompt));

        let connected = EngineEvent::StateChanged(ConnState::Connected { server_id: 1 });
        assert_eq!(
            translate(&connection, (Some(1), connected)),
            [BridgeEvent::ConnectionChanged {
                state: ConnectionState::Connected
            }]
        );
        let connection = lock(&connection);
        assert_eq!(connection.certificate_prompt, None);
        assert_eq!(connection.state, ConnectionState::Connected);
        assert_eq!(connection.server, Some(1));
    }

    #[test]
    fn a_disconnect_frees_the_connection_and_keeps_its_error() {
        let connection = connected_to(1);
        translate(&connection, (Some(1), prompt_event(1)));
        translate(&connection, (Some(1), EngineEvent::UserUpserted(user(5))));
        let ended = EngineEvent::StateChanged(ConnState::Disconnected {
            error: Some(EngineError::new(ErrorKind::CertificateChanged, "declined")),
        });
        let events = translate(&connection, (Some(1), ended));
        let [BridgeEvent::ConnectionChanged { state }] = events.as_slice() else {
            panic!("unexpected events {events:?}");
        };
        let connection = lock(&connection);
        assert_eq!(connection.server, None);
        assert_eq!(connection.certificate_prompt, None);
        assert!(connection.people.is_empty());
        assert_eq!(&connection.state, state);
        assert!(matches!(
            state,
            ConnectionState::Disconnected {
                error: Some(crate::BridgeError::CertificateChanged { .. })
            }
        ));
    }

    #[test]
    fn a_ban_ends_the_connection_as_banned() {
        let connection = connected_to(1);
        let ended = EngineEvent::StateChanged(ConnState::Disconnected {
            error: Some(EngineError::new(ErrorKind::Banned, "spamming")),
        });
        assert_eq!(
            translate(&connection, (Some(1), ended)),
            [BridgeEvent::ConnectionChanged {
                state: ConnectionState::Disconnected {
                    error: Some(crate::BridgeError::Banned {
                        detail: "spamming".into()
                    })
                }
            }]
        );
    }

    #[test]
    fn a_whisper_that_ended_by_itself_is_told() {
        let connection = synced(user(5));
        assert_eq!(
            translate(&connection, (Some(1), EngineEvent::WhisperEnded)),
            [BridgeEvent::WhisperEnded]
        );
        // The whisper of another connection is not this one's.
        assert_eq!(
            translate(&connection, (Some(2), EngineEvent::WhisperEnded)),
            []
        );
    }

    fn block(id: i64, own: &str, cert_hash: Option<&str>, name: &str) -> BlockedUser {
        BlockedUser {
            id,
            own_cert_hash: own.to_owned(),
            cert_hash: cert_hash.map(str::to_owned),
            name: name.to_owned(),
            server_id: Some(1),
            server_label: "Home".to_owned(),
            blocked_at: 0,
        }
    }

    fn with_cert(session: u32, cert_hash: &str) -> UserView {
        UserView {
            cert_hash: Some(cert_hash.to_owned()),
            ..user(session)
        }
    }

    #[test]
    fn a_block_marks_the_person_it_covers_and_only_for_the_identity_that_set_it() {
        let connection = synced(with_cert(5, "own"));
        let joined = |user: UserView| person_of(&connection, EngineEvent::UserUpserted(user));
        assert!(!joined(with_cert(6, "six")).blocked);
        assert!(!joined(user(7)).blocked);
        let blocked = |list: Vec<BlockedUser>| {
            translate(&connection, (None, EngineEvent::BlockedUsersChanged(list)))
                .into_iter()
                .map(|event| match event {
                    BridgeEvent::PersonChanged { person } => (person.session, person.blocked),
                    other => panic!("unexpected event {other:?}"),
                })
                .collect::<Vec<_>>()
        };
        // By certificate, and by name for a person without one.
        let list = vec![
            block(1, "own", Some("six"), "old name"),
            block(2, "own", None, "USER7"),
        ];
        assert_eq!(blocked(list.clone()), [(6, true), (7, true)]);
        // Nothing changed: nothing is sent again.
        assert_eq!(blocked(list), []);
        // A block of another identity of the user does not count on this connection.
        assert_eq!(
            blocked(vec![block(3, "other", Some("six"), "x")]),
            [(6, false), (7, false)]
        );
        // The user is never blocked by a block that fits their own name.
        assert_eq!(blocked(vec![block(4, "own", None, "user5")]), []);
        // A person who joins while blocked is marked from the start.
        lock(&connection).blocked = vec![block(5, "own", Some("eight"), "x")];
        assert!(joined(with_cert(8, "eight")).blocked);
    }

    #[test]
    fn an_app_that_understands_chat_requests_is_told() {
        let connection = synced(user(5));
        let joined = |features: Option<Vec<&str>>| {
            let mut other = user(6);
            other.mumcord_features = features.map(|f| f.into_iter().map(str::to_owned).collect());
            person_of(&connection, EngineEvent::UserUpserted(other)).supports_chat_requests
        };
        assert!(!joined(None));
        assert!(!joined(Some(vec!["files"])));
        assert!(joined(Some(vec!["files", "chat-request"])));
    }

    #[test]
    fn whoever_sent_the_mumcord_hello_uses_mumcord() {
        let connection = connected_to(1);
        assert!(!person_of(&connection, EngineEvent::UserUpserted(user(6))).uses_mumcord);
        let mut mumcord = user(7);
        mumcord.mumcord_features = Some(Vec::new());
        assert!(person_of(&connection, EngineEvent::UserUpserted(mumcord)).uses_mumcord);
    }

    #[test]
    fn a_person_carries_the_certificate_hash_and_registration_a_report_names() {
        let connection = connected_to(1);
        let guest = person_of(&connection, EngineEvent::UserUpserted(user(6)));
        assert_eq!((guest.cert_hash, guest.registered), (None, false));
        let mut member = with_cert(7, "0123456789abcdef0123456789abcdef01234567");
        member.registered = true;
        let member = person_of(&connection, EngineEvent::UserUpserted(member));
        assert_eq!(
            (member.cert_hash.as_deref(), member.registered),
            (Some("0123456789abcdef0123456789abcdef01234567"), true)
        );
    }

    #[test]
    fn a_bot_passes_whether_it_talks_and_its_modules_in_the_desktop_order() {
        let connection = connected_to(1);
        assert_eq!(
            person_of(&connection, EngineEvent::UserUpserted(user(6))).bot,
            None
        );
        let mut bot = user(7);
        bot.mumcord_bot = Some(mumcord_engine::mumcord::Bot {
            name: "mumbot".into(),
            product: "Mumbot".into(),
            version: Some("0.6.0".into()),
            modules: ["history", "peer", "zeta", "alpha", "webhook"]
                .map(str::to_owned)
                .to_vec(),
            voice: false,
        });
        assert_eq!(
            person_of(&connection, EngineEvent::UserUpserted(bot)).bot,
            Some(crate::types::PersonBot {
                voice: false,
                modules: ["peer", "history", "webhook", "alpha", "zeta"]
                    .map(str::to_owned)
                    .to_vec(),
                software: "Mumbot 0.6.0".into(),
            })
        );
    }

    #[test]
    fn channel_and_person_removals_pass_their_ids() {
        let connection = connected_to(1);
        assert_eq!(
            translate(&connection, (Some(1), EngineEvent::ChannelRemoved(7))),
            [BridgeEvent::ChannelRemoved { id: 7 }]
        );
        assert_eq!(
            translate(
                &connection,
                (
                    Some(1),
                    EngineEvent::UserRemoved {
                        session: 9,
                        actor: None,
                        reason: None,
                        ban: false,
                    }
                )
            ),
            [BridgeEvent::PersonRemoved { session: 9 }]
        );
    }

    #[test]
    fn talking_is_reported_as_the_changed_person() {
        let connection = connected_to(1);
        let joined = person_of(&connection, EngineEvent::UserUpserted(user(5)));
        assert!(!joined.talking && !joined.is_self);
        assert_eq!(joined.local_volume, 100);

        let talk = |talking| EngineEvent::TalkStateChanged {
            session: 5,
            talking,
        };
        assert!(person_of(&connection, talk(true)).talking);
        // Nothing new: no event. The voice pipeline's events may come without a server.
        assert_eq!(translate(&connection, (None, talk(true))), []);
        let stopped = translate(&connection, (None, talk(false)));
        assert!(
            matches!(stopped.as_slice(), [BridgeEvent::PersonChanged { person }] if !person.talking),
            "{stopped:?}"
        );
        // Someone the app was not told about yet.
        let unknown = EngineEvent::TalkStateChanged {
            session: 6,
            talking: true,
        };
        assert_eq!(translate(&connection, (Some(1), unknown)), []);
        // A later change of the person keeps what the bridge knows about them.
        assert!(person_of(&connection, talk(true)).talking);
        let mut muted = user(5);
        muted.self_mute = true;
        let person = person_of(&connection, EngineEvent::UserUpserted(muted));
        assert!(person.talking && person.self_muted);
    }

    #[test]
    fn cameras_are_reported_for_the_people_they_change() {
        let connection = connected_to(1);
        for session in [5, 6] {
            translate(
                &connection,
                (Some(1), EngineEvent::UserUpserted(user(session))),
            );
        }
        assert!(person_of(&connection, cameras(&[5])).camera);
        // 5 turns the camera off, 6 turns it on: both change, in the order of their sessions.
        let events = translate(&connection, (Some(1), cameras(&[6])));
        let flags: Vec<(u32, bool)> = events
            .iter()
            .map(|event| match event {
                BridgeEvent::PersonChanged { person } => (person.session, person.camera),
                other => panic!("unexpected event {other:?}"),
            })
            .collect();
        assert_eq!(flags, [(5, false), (6, true)]);
        assert_eq!(translate(&connection, (Some(1), cameras(&[6]))), []);
    }

    #[test]
    fn refusals_pass_the_servers_text_unless_the_engine_handled_them() {
        let connection = connected_to(1);
        let denied = |handled| EngineEvent::ServerDenied {
            error: EngineError::new(ErrorKind::PermissionDenied, "no entry"),
            channel_id: Some(3),
            kind: DenialKind::Text,
            permission: None,
            handled,
        };
        assert_eq!(
            translate(&connection, (Some(1), denied(false))),
            [BridgeEvent::ActionDenied {
                channel_id: Some(3),
                detail: "no entry".into()
            }]
        );
        assert_eq!(translate(&connection, (Some(1), denied(true))), []);
        let asked = EngineEvent::ChannelPassword {
            channel_id: 3,
            state: mumcord_engine::ChannelPasswordState::Required,
        };
        assert_eq!(
            translate(&connection, (Some(1), asked)),
            [BridgeEvent::ChannelPasswordChanged {
                channel_id: 3,
                state: ChannelPasswordState::Required
            }]
        );
    }

    /// The activity entries among `events`.
    fn activity(events: &[BridgeEvent]) -> Vec<ActivityEntry> {
        events
            .iter()
            .filter_map(|event| match event {
                BridgeEvent::ActivityAdded { entry } => Some(entry.clone()),
                _ => None,
            })
            .collect()
    }

    fn named_channels(connection: &SharedConnection) {
        let mut connection = lock(connection);
        connection.channel_names.insert(1, "Lobby".into());
        connection.channel_names.insert(2, "Gaming".into());
    }

    #[test]
    fn bots_make_no_activity() {
        let connection = synced(user(5));
        let mut bot = user(8);
        bot.mumcord_bot = Some(mumcord_engine::mumcord::Bot {
            name: "mumbot".into(),
            product: "Mumbot".into(),
            version: None,
            modules: vec!["peer".into()],
            voice: false,
        });
        let joined = translate(
            &connection,
            (Some(1), EngineEvent::UserUpserted(bot.clone())),
        );
        assert_eq!(activity(&joined), []);
        bot.channel_id = 2;
        let moved = translate(&connection, (Some(1), EngineEvent::UserUpserted(bot)));
        assert_eq!(activity(&moved), []);
        let left = translate(
            &connection,
            (
                Some(1),
                EngineEvent::UserRemoved {
                    session: 8,
                    actor: None,
                    reason: None,
                    ban: false,
                },
            ),
        );
        assert_eq!(activity(&left), []);
    }

    #[test]
    fn joins_moves_and_leaves_after_the_sync_are_activity() {
        let connection = synced(user(5));
        named_channels(&connection);
        let upsert =
            |user: UserView| translate(&connection, (Some(1), EngineEvent::UserUpserted(user)));

        let joined = activity(&upsert(user(6)));
        assert_eq!(joined.len(), 1);
        assert_eq!(joined[0].kind, ActivityKind::Joined);
        assert_eq!((joined[0].session, joined[0].name.as_str()), (6, "user6"));
        assert!(!joined[0].is_self);
        assert_eq!(joined[0].channel_id, Some(1));
        assert_eq!(joined[0].channel_name.as_deref(), Some("Lobby"));

        // A change that is no move is no activity.
        let mut muted = user(6);
        muted.self_mute = true;
        assert_eq!(activity(&upsert(muted)), []);

        let mut moved = user(6);
        moved.channel_id = 2;
        let entry = activity(&upsert(moved));
        assert_eq!(entry[0].kind, ActivityKind::Moved);
        assert_eq!(entry[0].channel_name.as_deref(), Some("Gaming"));

        let mut own = user(5);
        own.channel_id = 2;
        assert!(activity(&upsert(own))[0].is_self);

        let left = activity(&translate(
            &connection,
            (
                Some(1),
                EngineEvent::UserRemoved {
                    session: 6,
                    actor: None,
                    reason: None,
                    ban: false,
                },
            ),
        ));
        assert_eq!(left[0].kind, ActivityKind::Left);
        assert_eq!(left[0].name, "user6");
        assert_eq!(left[0].channel_id, None);
        // A session nobody knew leaves no entry.
        assert_eq!(
            activity(&translate(
                &connection,
                (
                    Some(1),
                    EngineEvent::UserRemoved {
                        session: 9,
                        actor: None,
                        reason: None,
                        ban: false,
                    }
                )
            )),
            []
        );

        let log = lock(&connection).activity.newest_first();
        let kinds: Vec<ActivityKind> = log.iter().map(|entry| entry.kind).collect();
        assert_eq!(
            kinds,
            [
                ActivityKind::Left,
                ActivityKind::Moved,
                ActivityKind::Moved,
                ActivityKind::Joined
            ]
        );
        assert!(log.windows(2).all(|pair| pair[0].id > pair[1].id));
    }

    #[test]
    fn kicks_and_bans_name_who_did_it_and_why() {
        let connection = synced(user(5));
        for session in 6..=9 {
            translate(
                &connection,
                (Some(1), EngineEvent::UserUpserted(user(session))),
            );
        }
        let removed = |session, actor, reason: Option<&str>, ban| {
            let entries = activity(&translate(
                &connection,
                (
                    Some(1),
                    EngineEvent::UserRemoved {
                        session,
                        actor,
                        reason: reason.map(str::to_owned),
                        ban,
                    },
                ),
            ));
            let entry = entries.into_iter().next().expect("an entry");
            (entry.kind, entry.actor_name, entry.reason)
        };

        assert_eq!(
            removed(6, Some(5), Some("cool down"), false),
            (
                ActivityKind::Kicked,
                Some("user5".into()),
                Some("cool down".into())
            )
        );
        assert_eq!(
            removed(7, Some(9), Some("spam"), true),
            (
                ActivityKind::Banned,
                Some("user9".into()),
                Some("spam".into())
            )
        );
        // The server named nobody, or someone the bridge does not know; a blank reason is none.
        assert_eq!(
            removed(8, None, None, true),
            (ActivityKind::Banned, None, None)
        );
        assert_eq!(
            removed(9, Some(42), Some("  "), false),
            (ActivityKind::Kicked, None, None)
        );
    }

    #[test]
    fn leaving_without_an_actor_or_a_ban_is_no_kick() {
        let connection = synced(user(5));
        translate(&connection, (Some(1), EngineEvent::UserUpserted(user(6))));
        let entries = activity(&translate(
            &connection,
            (
                Some(1),
                EngineEvent::UserRemoved {
                    session: 6,
                    actor: None,
                    reason: Some("bye".into()),
                    ban: false,
                },
            ),
        ));
        assert_eq!(entries[0].kind, ActivityKind::Left);
        assert_eq!(
            (entries[0].actor_name.clone(), entries[0].reason.clone()),
            (None, None)
        );
    }

    #[test]
    fn the_state_before_the_sync_is_no_activity() {
        let connection = connected_to(1);
        let events = translate(&connection, (Some(1), EngineEvent::UserUpserted(user(6))));
        assert_eq!(activity(&events), []);
        assert_eq!(
            activity(&translate(
                &connection,
                (
                    Some(1),
                    EngineEvent::UserRemoved {
                        session: 6,
                        actor: None,
                        reason: None,
                        ban: false,
                    }
                )
            )),
            []
        );
    }

    #[test]
    fn the_log_keeps_the_last_200_entries_and_ends_with_the_connection() {
        let connection = synced(user(5));
        for session in 10..120 {
            translate(
                &connection,
                (Some(1), EngineEvent::UserUpserted(user(session))),
            );
            translate(
                &connection,
                (
                    Some(1),
                    EngineEvent::UserRemoved {
                        session,
                        actor: None,
                        reason: None,
                        ban: false,
                    },
                ),
            );
        }
        let log = lock(&connection).activity.newest_first();
        assert_eq!(log.len(), crate::activity::MAX_ENTRIES);
        assert_eq!((log[0].kind, log[0].session), (ActivityKind::Left, 119));
        assert_eq!(log.last().map(|entry| entry.session), Some(20));

        let ended = EngineEvent::StateChanged(ConnState::Disconnected { error: None });
        translate(&connection, (Some(1), ended));
        assert_eq!(lock(&connection).activity.newest_first(), []);
    }

    #[test]
    fn streams_that_start_and_stop_are_activity() {
        let connection = synced(user(5));
        named_channels(&connection);
        for session in [6, 7] {
            translate(
                &connection,
                (Some(1), EngineEvent::UserUpserted(user(session))),
            );
        }
        let entries = {
            let mut connection = lock(&connection);
            let started = connection.stream_activity(&HashSet::from([7]), &HashSet::from([6]));
            activity(&started)
        };
        let seen: Vec<(ActivityKind, u32)> = entries
            .iter()
            .map(|entry| (entry.kind, entry.session))
            .collect();
        assert_eq!(
            seen,
            [
                (ActivityKind::StreamStarted, 6),
                (ActivityKind::StreamStopped, 7)
            ]
        );
        assert_eq!(entries[0].channel_name.as_deref(), Some("Lobby"));
        assert_eq!(entries[1].channel_id, None);
    }

    #[test]
    fn a_changed_avatar_or_comment_is_told_as_a_profile_change() {
        let connection = synced(user(5));
        translate(&connection, (Some(1), EngineEvent::UserUpserted(user(6))));
        let profile_changed = |user: UserView| {
            translate(&connection, (Some(1), EngineEvent::UserUpserted(user)))
                .contains(&BridgeEvent::ProfileChanged { session: 6 })
        };
        let mut avatar = user(6);
        avatar.has_avatar = true;
        avatar.avatar_hash = Some("aa".into());
        assert!(profile_changed(avatar.clone()));
        assert!(!profile_changed(avatar.clone()));
        avatar.avatar_hash = Some("bb".into());
        assert!(profile_changed(avatar.clone()));
        avatar.has_comment = true;
        avatar.comment_hash = Some("c1".into());
        assert!(profile_changed(avatar.clone()));
        // A replaced comment, the user's own included, has a new hash.
        avatar.comment_hash = Some("c2".into());
        assert!(profile_changed(avatar.clone()));
        avatar.channel_id = 2;
        assert!(!profile_changed(avatar));
    }

    #[test]
    fn notifications_follow_their_switches() {
        let notification = |kind| BridgeEvent::ChatNotification {
            notification: ChatNotification {
                chat: ChatId::Channel { channel_id: 1 },
                kind,
                sender_name: "Maya".into(),
                preview: "hi".into(),
                message_id: "1".into(),
            },
        };
        let settings = |private, mentions| AppSettings {
            language: None,
            link_previews: true,
            preview_cache_days: Some(7),
            history_max_age_days: None,
            notify_private_messages: private,
            notify_mentions: mentions,
            direct_connections: crate::DirectConnections::Ask,
            emoji_skin_tone: 0,
        };
        let pm = notification(NotificationKind::PrivateMessage);
        let mention = notification(NotificationKind::Mention);
        assert!(notifies(&settings(true, false), &pm));
        assert!(!notifies(&settings(true, false), &mention));
        assert!(!notifies(&settings(false, true), &pm));
        assert!(notifies(&settings(false, true), &mention));
        assert!(notifies(
            &settings(false, false),
            &BridgeEvent::WhisperEnded
        ));
    }

    #[test]
    fn connection_figures_name_a_bots_software_and_stay_with_their_server() {
        let connection = synced(user(5));
        let mut bot = user(6);
        bot.mumcord_bot = Some(mumcord_engine::mumcord::Bot {
            name: "mumbot".into(),
            product: "Mumbot".into(),
            version: Some("0.6.0".into()),
            modules: Vec::new(),
            voice: false,
        });
        translate(&connection, (Some(1), EngineEvent::UserUpserted(bot)));
        let stats = mumcord_engine::UserStatsView {
            session: 6,
            ping_ms: Some(20.0),
            client_release: Some("Mumcord 0.4.0".into()),
            ..mumcord_engine::UserStatsView::default()
        };
        let events = translate(
            &connection,
            (Some(1), EngineEvent::UserStatsChanged(stats.clone())),
        );
        let [BridgeEvent::PersonConnectionChanged { info }] = events.as_slice() else {
            panic!("expected the connection figures, got {events:?}");
        };
        assert_eq!(
            (info.session, info.ping_ms, info.client.as_deref()),
            (6, Some(20), Some("Mumbot 0.6.0"))
        );
        assert!(translate(&connection, (Some(2), EngineEvent::UserStatsChanged(stats))).is_empty());
    }

    #[test]
    fn a_relay_change_asks_to_read_the_server_info_again() {
        let connection = synced(user(5));
        let relay = mumcord_engine::peer::RelayInfo::default();
        assert_eq!(
            translate(
                &connection,
                (Some(1), EngineEvent::RelayChanged(relay.clone()))
            ),
            [BridgeEvent::ServerInfoChanged]
        );
        assert!(translate(&connection, (Some(2), EngineEvent::RelayChanged(relay))).is_empty());
    }
}
