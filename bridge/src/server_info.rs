// SPDX-License-Identifier: AGPL-3.0-only

//! Server info and a person's connection info (Spec 5 FR-5.134, decision D-19).
//!
//! "Server info" shows the rows of the desktop's server info panel that make sense on a phone:
//! address, version, the certificate and the relay rows. It is read with
//! [`MumcordEngine::server_info`]; [`BridgeEvent::ServerInfoChanged`] says when to read it
//! again. Reading it sends nothing to the server.
//!
//! "Connection info" shows the figures the server returns about one person (Mumble UserStats):
//! [`MumcordEngine::watch_person_connection`] names the person whose sheet shows them, and the
//! answers arrive as [`BridgeEvent::PersonConnectionChanged`]. The engine paces the requests (at
//! most one every 2 s, each person at most every 30 s). A Mumble 1.6 server also sends the loss
//! and late packets of its recent time window; older servers do not.
//!
//! Everything here that comes from the server or from other clients is untrusted plain text.

use mumcord_engine::peer::{RelayInfo, RelayStatus, RelayUnavailable, RelayUse};
use mumcord_engine::{ServerInfoView, UserStatsView, UserView, VoiceTransportKind};

use crate::engine::{MumcordEngine, connected_server};
use crate::error::BridgeError;
#[cfg(doc)]
use crate::events::BridgeEvent;

/// Cap for the client and system texts another client sends about itself, as on the desktop.
const MAX_CLIENT_TEXT_CHARS: usize = 64;

/// What the server info shows about the connected server.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ServerInfo {
    /// `host:port` as connected to.
    pub address: Option<String>,
    /// Mumble protocol version of the server, e.g. "1.5.735".
    pub version: Option<String>,
    /// Operating system the server reports.
    pub os: Option<String>,
    pub certificate: ServerCertificate,
    pub relay: ServerRelay,
}

/// The server's TLS certificate.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ServerCertificate {
    /// The user trusted it and it has not changed since.
    pub trusted: bool,
    pub issuer: Option<String>,
    pub valid_from: Option<String>,
    pub valid_until: Option<String>,
    /// SHA-256 fingerprint as shown to the user.
    pub fingerprint: Option<String>,
}

/// The relay rows (desktop `RelayRows`): "Mumbot", "Mumbot version", "Mumpeer relay", "Mumpeer
/// version" and "Relay allows".
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ServerRelay {
    /// User names of the bots announcing a relay; empty: "No".
    pub bots: Vec<String>,
    /// A Mumbot is connected: the "Mumbot version" row is shown.
    pub mumbot_running: bool,
    /// The running Mumbot version, or the oldest and newest ("0.4.1 – 0.6.1") when several run
    /// different ones; `None` when none announces one ("—").
    pub mumbot_version: Option<String>,
    pub state: RelayState,
    /// Host of the announced relay; `None` without a relay, then there is no "Mumpeer version"
    /// row.
    pub host: Option<String>,
    /// The version the relay reports; `None` shows "—".
    pub version: Option<String>,
    /// What the relay may be used for, in the order of the desktop; only listed while the relay
    /// is available.
    pub uses: Vec<RelayAllowedUse>,
}

/// The value of the "Mumpeer relay" row.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RelayState {
    /// No relay announced: "No".
    None,
    Available,
    /// "The relay bot left the server."
    BotLeft,
    /// "The relay is not reachable right now (reported by the relay bot)."
    RelayDown,
    /// Unavailable for another reason.
    Unavailable,
    /// The relay of this server changed and is not trusted.
    Untrusted,
    /// Two relays are announced; none is used.
    Conflict,
}

/// A use the server's relay allows ("Relay allows: …").
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RelayAllowedUse {
    Images,
    Files,
    ScreenSharing,
    Cameras,
}

/// The voice transport of a person.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum VoiceTransport {
    Udp,
    Tcp,
}

/// Lost and late voice packets over the server's recent time window (Mumble 1.6 servers).
/// Shares are in per mille (0–1000), so that the one decimal of a percent the apps show is exact.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct RecentPackets {
    /// Length of the window in seconds; a server setting.
    pub window_secs: u32,
    /// `None` when no voice packet was counted within the window.
    pub loss_permille: Option<u16>,
    pub late_permille: Option<u16>,
}

/// A person's connection figures as the server returned them; `None` where it returned none
/// (which figures a server returns depends on the user's permissions). Shares are in per mille
/// (0–1000).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PersonConnection {
    pub session: u32,
    pub ping_ms: Option<u32>,
    /// Lost voice packets in both directions since the person connected.
    pub loss_permille: Option<u16>,
    /// Late voice packets in both directions since the person connected.
    pub late_permille: Option<u16>,
    pub recent: Option<RecentPackets>,
    pub bandwidth_kbps: Option<u32>,
    pub transport: Option<VoiceTransport>,
    /// The client, e.g. "Mumble 1.5.735", or for a bot the software its hello names, e.g.
    /// "Mumbot 0.6.0" (untrusted plain text, capped).
    pub client: Option<String>,
    /// Operating system and its version (untrusted plain text, capped).
    pub os: Option<String>,
}

#[uniffi::export]
impl MumcordEngine {
    /// The server info of the connected server; `None` until the server is synced. Fails with
    /// `NotConnected` without a connection.
    pub async fn server_info(&self) -> Result<Option<ServerInfo>, BridgeError> {
        let (engine, connection) = (self.engine.clone(), self.connection.clone());
        self.run(async move {
            let server = connected_server(&connection)?;
            let Some(snapshot) = engine.snapshot_of(server) else {
                return Ok(None);
            };
            let relay = engine.relay_info(server);
            Ok(Some(server_info(&snapshot.info, &relay, &snapshot.users)))
        })
        .await
    }

    /// Names the person whose connection info is shown, `None` when none is shown any more.
    /// Their figures arrive as `PersonConnectionChanged` and are asked for again every 30 s
    /// while shown. Fails with `NotConnected` without a connection.
    pub async fn watch_person_connection(&self, session: Option<u32>) -> Result<(), BridgeError> {
        let (engine, connection) = (self.engine.clone(), self.connection.clone());
        self.run(async move {
            let server = connected_server(&connection)?;
            engine.user_stats_watch(server, session.into_iter().collect())?;
            Ok(())
        })
        .await
    }
}

fn text(value: Option<&str>) -> Option<String> {
    value
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

pub(crate) fn server_info(
    info: &ServerInfoView,
    relay: &RelayInfo,
    users: &[UserView],
) -> ServerInfo {
    let address = info
        .server_address
        .as_deref()
        .filter(|host| !host.is_empty())
        .map(|host| match info.server_port {
            Some(port) => format!("{host}:{port}"),
            None => host.to_owned(),
        });
    ServerInfo {
        address,
        version: text(Some(&info.version)),
        os: text(info.os.as_deref()),
        certificate: ServerCertificate {
            trusted: info.tls_trusted,
            issuer: text(info.tls_issuer.as_deref()),
            valid_from: text(info.tls_valid_from.as_deref()),
            valid_until: text(info.tls_valid_until.as_deref()),
            fingerprint: text(info.tls_fingerprint.as_deref()),
        },
        relay: server_relay(relay, users),
    }
}

fn server_relay(relay: &RelayInfo, users: &[UserView]) -> ServerRelay {
    let state = match relay.status {
        RelayStatus::None => RelayState::None,
        RelayStatus::Available => RelayState::Available,
        RelayStatus::Unavailable(RelayUnavailable::BotLeft) => RelayState::BotLeft,
        RelayStatus::Unavailable(RelayUnavailable::RelayDown) => RelayState::RelayDown,
        RelayStatus::Unavailable(_) => RelayState::Unavailable,
        RelayStatus::Untrusted { .. } => RelayState::Untrusted,
        RelayStatus::Conflict => RelayState::Conflict,
    };
    // Only a usable relay has uses worth listing (FR-7.7).
    let uses = if state == RelayState::Available {
        [
            (RelayUse::Images, RelayAllowedUse::Images),
            (RelayUse::Files, RelayAllowedUse::Files),
            (RelayUse::ScreenShare, RelayAllowedUse::ScreenSharing),
            (RelayUse::Camera, RelayAllowedUse::Cameras),
        ]
        .into_iter()
        .filter(|(engine_use, _)| relay.uses.contains(engine_use))
        .map(|(_, shown)| shown)
        .collect()
    } else {
        Vec::new()
    };
    let mumbot = mumbot_versions(users);
    ServerRelay {
        bots: relay.bots.clone(),
        mumbot_running: mumbot.is_some(),
        mumbot_version: mumbot.flatten(),
        state,
        host: text(relay.host.as_deref()),
        version: text(relay.version.as_deref()),
        uses,
    }
}

/// A version number `major.minor.patch` with an optional pre-release, as the desktop orders
/// them; `None` for anything else.
/// `major.minor.patch` and the pre-release, if any.
type ParsedVersion<'a> = ((u64, u64, u64), Option<&'a str>);

fn parse_version(text: &str) -> Option<ParsedVersion<'_>> {
    let text = text.strip_prefix('v').unwrap_or(text);
    let text = text.split_once('+').map_or(text, |(version, _)| version);
    let (numbers, pre) = match text.split_once('-') {
        Some((numbers, pre)) => (numbers, Some(pre)),
        None => (text, None),
    };
    let mut parts = numbers.split('.').map(|part| {
        (!part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()))
            .then(|| part.parse::<u64>().ok())
            .flatten()
    });
    let version = (parts.next()??, parts.next()??, parts.next()??);
    if parts.next().is_some() || pre.is_some_and(str::is_empty) {
        return None;
    }
    Some((version, pre))
}

/// Order of two parsed versions; a pre-release comes before its release.
fn compare_versions(a: &ParsedVersion<'_>, b: &ParsedVersion<'_>) -> std::cmp::Ordering {
    a.0.cmp(&b.0).then_with(|| match (a.1, b.1) {
        (None, None) => std::cmp::Ordering::Equal,
        (None, Some(_)) => std::cmp::Ordering::Greater,
        (Some(_), None) => std::cmp::Ordering::Less,
        (Some(a), Some(b)) => a.cmp(b),
    })
}

/// What the "Mumbot version" row shows (desktop `mumbotVersions`): `None` when no Mumbot is
/// connected, else the running version, or the oldest and the newest when several Mumbots run
/// different ones. The inner value is `None` when none announces a version.
fn mumbot_versions(users: &[UserView]) -> Option<Option<String>> {
    let announced: Vec<Option<&str>> = users
        .iter()
        .filter_map(|user| user.mumcord_bot.as_ref())
        .filter(|bot| bot.product.eq_ignore_ascii_case("mumbot"))
        .map(|bot| bot.version.as_deref())
        .collect();
    if announced.is_empty() {
        return None;
    }
    let mut parsed: Vec<(&str, _)> = announced
        .iter()
        .flatten()
        .filter_map(|text| parse_version(text).map(|version| (*text, version)))
        .collect();
    parsed.sort_by(|a, b| compare_versions(&a.1, &b.1));
    let (Some(oldest), Some(newest)) = (parsed.first(), parsed.last()) else {
        return Some(announced.into_iter().flatten().next().map(str::to_owned));
    };
    Some(Some(if compare_versions(&oldest.1, &newest.1).is_eq() {
        oldest.0.to_owned()
    } else {
        format!("{} – {}", oldest.0, newest.0)
    }))
}

/// A share of 0–100 % in per mille, rounded.
fn permille(percent: Option<f32>) -> Option<u16> {
    percent
        .filter(|percent| percent.is_finite())
        .map(|percent| (percent.clamp(0.0, 100.0) * 10.0).round() as u16)
}

fn capped(text: &str) -> Option<String> {
    let text = text.trim();
    (!text.is_empty()).then(|| text.chars().take(MAX_CLIENT_TEXT_CHARS).collect())
}

/// The figures of `view` for the connection info; `person` is the person as last reported,
/// whose bot hello names the client software.
pub(crate) fn person_connection(
    view: &UserStatsView,
    person: Option<&UserView>,
) -> PersonConnection {
    // What a bot's hello announces wins over the Mumble release string, which older bots fill
    // with "Mumcord <version>" (issue #459).
    let announced = person
        .and_then(|person| person.mumcord_bot.as_ref())
        .filter(|bot| !bot.product.is_empty())
        .map(|bot| match &bot.version {
            Some(version) => format!("{} {version}", bot.product),
            None => bot.product.clone(),
        });
    let client = announced
        .or_else(|| view.client_release.clone())
        .or_else(|| view.client_version.clone())
        .and_then(|text| capped(&text));
    let os = view.os.as_deref().and_then(|os| match &view.os_version {
        Some(version) => capped(&format!("{os} {version}")),
        None => capped(os),
    });
    PersonConnection {
        session: view.session,
        ping_ms: view.ping_ms.map(|ms| ms.round() as u32),
        loss_permille: permille(view.loss_percent),
        late_permille: permille(view.late_percent),
        recent: view.rolling.map(|rolling| RecentPackets {
            window_secs: rolling.window_secs,
            loss_permille: permille(rolling.loss_percent),
            late_permille: permille(rolling.late_percent),
        }),
        bandwidth_kbps: view.bandwidth_kbps,
        transport: view.transport.map(|transport| match transport {
            VoiceTransportKind::Udp => VoiceTransport::Udp,
            VoiceTransportKind::Tcp => VoiceTransport::Tcp,
        }),
        client,
        os,
    }
}

#[cfg(test)]
mod tests {
    use mumcord_engine::RollingStatsView;
    use mumcord_engine::mumcord::Bot;

    use super::*;

    fn info() -> ServerInfoView {
        ServerInfoView {
            version: "1.5.735".into(),
            release: Some("1.5.735".into()),
            os: Some("Linux".into()),
            follow_supported: false,
            welcome_text: None,
            default_channel_id: None,
            max_message_length: 0,
            max_image_message_length: 0,
            allow_html: true,
            max_bandwidth: None,
            max_users: None,
            recording_allowed: None,
            server_label: Some("Test".into()),
            server_address: Some("10.0.2.2".into()),
            server_port: Some(64838),
            tls_fingerprint: Some("AA:BB".into()),
            users_online: 2,
            session_id: Some(5),
            registered: false,
            current_channel_permissions: None,
            mumcord_users: 1,
            tls_trusted: true,
            tls_issuer: Some("Mumcord test CA".into()),
            tls_valid_from: Some("2026-01-01".into()),
            tls_valid_until: Some("2027-01-01".into()),
            tls_certificate_pem: None,
        }
    }

    fn user(session: u32, bot: Option<(&str, Option<&str>)>) -> UserView {
        UserView {
            session,
            channel_id: 0,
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
            mumcord_bot: bot.map(|(product, version)| Bot {
                name: product.to_lowercase(),
                product: product.into(),
                version: version.map(str::to_owned),
                modules: Vec::new(),
                voice: false,
            }),
        }
    }

    fn available_relay(version: Option<&str>) -> RelayInfo {
        RelayInfo {
            bots: vec!["relaybot".into()],
            host: Some("relay.example".into()),
            status: RelayStatus::Available,
            uses: vec![RelayUse::Files, RelayUse::Images, RelayUse::PluginData],
            version: version.map(str::to_owned),
            ..RelayInfo::default()
        }
    }

    #[test]
    fn the_server_rows_come_from_the_engine_view() {
        let shown = server_info(&info(), &RelayInfo::default(), &[]);
        assert_eq!(shown.address.as_deref(), Some("10.0.2.2:64838"));
        assert_eq!(shown.version.as_deref(), Some("1.5.735"));
        assert_eq!(shown.os.as_deref(), Some("Linux"));
        assert_eq!(
            shown.certificate,
            ServerCertificate {
                trusted: true,
                issuer: Some("Mumcord test CA".into()),
                valid_from: Some("2026-01-01".into()),
                valid_until: Some("2027-01-01".into()),
                fingerprint: Some("AA:BB".into()),
            }
        );
    }

    #[test]
    fn blank_values_are_left_out() {
        let mut view = info();
        view.version = String::new();
        view.os = Some("  ".into());
        view.server_address = None;
        let shown = server_info(&view, &RelayInfo::default(), &[]);
        assert_eq!((shown.address, shown.version, shown.os), (None, None, None));
    }

    #[test]
    fn without_a_relay_there_is_no_host_and_so_no_mumpeer_version_row() {
        let relay = server_info(&info(), &RelayInfo::default(), &[]).relay;
        assert_eq!(relay.state, RelayState::None);
        assert_eq!(relay.host, None);
        assert!(relay.bots.is_empty() && relay.uses.is_empty() && !relay.mumbot_running);
    }

    #[test]
    fn an_available_relay_lists_its_version_and_its_uses_in_the_desktop_order() {
        let relay = server_info(&info(), &available_relay(Some("0.9.2")), &[]).relay;
        assert_eq!(relay.state, RelayState::Available);
        assert_eq!(relay.host.as_deref(), Some("relay.example"));
        assert_eq!(relay.version.as_deref(), Some("0.9.2"));
        assert_eq!(
            relay.uses,
            [RelayAllowedUse::Images, RelayAllowedUse::Files]
        );
    }

    #[test]
    fn a_relay_without_a_version_keeps_its_row_empty() {
        let relay = server_info(&info(), &available_relay(None), &[]).relay;
        assert!(relay.host.is_some());
        assert_eq!(relay.version, None);
    }

    #[test]
    fn an_unusable_relay_lists_no_uses() {
        let mut engine_relay = available_relay(Some("0.9.2"));
        engine_relay.status = RelayStatus::Untrusted {
            kept_blocked: false,
        };
        let relay = server_info(&info(), &engine_relay, &[]).relay;
        assert_eq!(relay.state, RelayState::Untrusted);
        assert!(relay.uses.is_empty());
        engine_relay.status = RelayStatus::Unavailable(RelayUnavailable::BotLeft);
        assert_eq!(
            server_info(&info(), &engine_relay, &[]).relay.state,
            RelayState::BotLeft
        );
        engine_relay.status = RelayStatus::Unavailable(RelayUnavailable::Unreachable);
        assert_eq!(
            server_info(&info(), &engine_relay, &[]).relay.state,
            RelayState::Unavailable
        );
    }

    #[test]
    fn the_mumbot_version_row_follows_the_connected_mumbots() {
        let relay = |users: &[UserView]| server_info(&info(), &RelayInfo::default(), users).relay;
        let none = relay(&[user(1, None), user(2, Some(("Musicbot", Some("1.0.0"))))]);
        assert!(!none.mumbot_running);
        let one = relay(&[user(1, Some(("Mumbot", Some("0.6.0"))))]);
        assert!(one.mumbot_running);
        assert_eq!(one.mumbot_version.as_deref(), Some("0.6.0"));
        let several = relay(&[
            user(1, Some(("Mumbot", Some("0.6.1")))),
            user(2, Some(("mumbot", Some("0.4.1")))),
            user(3, Some(("Mumbot", Some("0.5.0-rc.1")))),
        ]);
        assert_eq!(several.mumbot_version.as_deref(), Some("0.4.1 – 0.6.1"));
        let same = relay(&[
            user(1, Some(("Mumbot", Some("0.6.0")))),
            user(2, Some(("Mumbot", Some("0.6.0")))),
        ]);
        assert_eq!(same.mumbot_version.as_deref(), Some("0.6.0"));
        let silent = relay(&[user(1, Some(("Mumbot", None)))]);
        assert!(silent.mumbot_running);
        assert_eq!(silent.mumbot_version, None);
        let odd = relay(&[user(1, Some(("Mumbot", Some("nightly"))))]);
        assert_eq!(odd.mumbot_version.as_deref(), Some("nightly"));
    }

    #[test]
    fn a_pre_release_comes_before_its_release() {
        let parse = |text| parse_version(text).unwrap();
        assert!(compare_versions(&parse("1.0.0-rc.1"), &parse("1.0.0")).is_lt());
        assert!(compare_versions(&parse("v1.2.0"), &parse("1.10.0")).is_lt());
        assert_eq!(parse_version("1.2"), None);
        assert_eq!(parse_version("1.2.x"), None);
        assert_eq!(parse_version("1.2.3-"), None);
    }

    fn stats(rolling: Option<RollingStatsView>) -> UserStatsView {
        UserStatsView {
            session: 7,
            ping_ms: Some(41.6),
            transport: Some(VoiceTransportKind::Udp),
            loss_percent: Some(1.25),
            late_percent: Some(0.5),
            bandwidth_kbps: Some(72),
            rolling,
            client_release: Some("Mumble 1.5.735".into()),
            client_version: Some("1.5.735".into()),
            os: Some("Android".into()),
            os_version: Some("16".into()),
        }
    }

    #[test]
    fn the_connection_figures_of_an_older_server_have_no_recent_window() {
        let shown = person_connection(&stats(None), Some(&user(7, None)));
        assert_eq!(
            shown,
            PersonConnection {
                session: 7,
                ping_ms: Some(42),
                loss_permille: Some(13),
                late_permille: Some(5),
                recent: None,
                bandwidth_kbps: Some(72),
                transport: Some(VoiceTransport::Udp),
                client: Some("Mumble 1.5.735".into()),
                os: Some("Android 16".into()),
            }
        );
    }

    #[test]
    fn a_mumble_1_6_server_adds_the_recent_window() {
        let rolling = RollingStatsView {
            window_secs: 300,
            loss_percent: Some(3.0),
            late_percent: None,
        };
        let shown = person_connection(&stats(Some(rolling)), None);
        assert_eq!(
            shown.recent,
            Some(RecentPackets {
                window_secs: 300,
                loss_permille: Some(30),
                late_permille: None,
            })
        );
    }

    #[test]
    fn a_bot_names_its_own_software_as_the_client() {
        let bot = user(7, Some(("Mumbot", Some("0.6.0"))));
        assert_eq!(
            person_connection(&stats(None), Some(&bot))
                .client
                .as_deref(),
            Some("Mumbot 0.6.0")
        );
    }

    #[test]
    fn client_texts_are_capped_and_missing_figures_stay_missing() {
        let mut view = UserStatsView {
            session: 3,
            ..UserStatsView::default()
        };
        view.client_release = Some("x".repeat(200));
        view.os = Some("  ".into());
        view.loss_percent = Some(f32::NAN);
        view.late_percent = Some(250.0);
        let shown = person_connection(&view, None);
        assert_eq!(
            (shown.loss_permille, shown.late_permille),
            (None, Some(1000))
        );
        assert_eq!(shown.client.map(|text| text.chars().count()), Some(64));
        assert_eq!(shown.os, None);
        assert_eq!(
            (shown.ping_ms, shown.transport, shown.recent),
            (None, None, None)
        );
    }
}
