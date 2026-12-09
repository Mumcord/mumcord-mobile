// SPDX-License-Identifier: AGPL-3.0-only

//! Voice quality (mobile issues #48 and #49): the noise suppression level, the own bitrate cap,
//! Music quality, low-latency mode, the audio profiles per channel and the live figures of the
//! voice quality panel. The values are the desktop's settings in the shared settings store
//! (desktop FR-2.64, FR-3.62 … FR-3.65), so the engine applies them as it does on the desktop:
//! live, and with a channel's profile layered on top while the user is in that channel.
//!
//! [`MumcordEngine::voice_settings`] reads them; [`BridgeEvent::VoiceSettingsChanged`] says when
//! the server's maximum or the profile in effect changed. The live figures are read with
//! [`MumcordEngine::voice_link`] while a screen shows them; reading them sends nothing.

use mumcord_engine::store::{ChannelAudioProfile as StoreProfile, NoiseBackend};
use mumcord_engine::{ActiveAudioProfile as EngineActive, ConnectionStatsView, Engine, Settings};
use mumcord_engine::{ServerId, VoiceTransportKind};

use crate::engine::{MumcordEngine, connected_server};
use crate::error::BridgeError;
#[cfg(doc)]
use crate::events::BridgeEvent;

/// Lowest bitrate cap the sliders offer, in kbit/s (desktop FR-2.64).
const BITRATE_MIN_KBPS: u32 = 16;
/// Opus' own limit, in kbit/s: the highest cap there is, "Max" in a channel profile.
const BITRATE_OPUS_MAX_KBPS: u32 = 510;

/// How much noise is taken out of the microphone (Settings → Voice). The phone system's own
/// echo cancellation runs before it at every level.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum NoiseSuppression {
    /// The microphone as it is.
    Off,
    /// A classic filter for steady noise, the lowest processor and battery use.
    Light,
    /// Removes most background noise; the default.
    Standard,
    /// "Advanced (AI)", Beta: removes more noise for about three times the processor and 10 ms
    /// more delay.
    Advanced,
}

/// Music quality, low-latency mode and the own bitrate cap.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct VoiceQualitySettings {
    /// Tunes the encoder for music and turns off noise suppression and automatic volume.
    pub music_quality: bool,
    /// Beta, for playing music together: 10 ms packets, a minimal jitter buffer, and noise
    /// suppression and automatic volume off. Includes Music quality.
    pub low_latency: bool,
    /// Own bitrate cap in kbit/s (16 … 510); `None` is "Max", the highest bitrate the server
    /// allows.
    pub bitrate_kbps: Option<u32>,
}

/// One channel's audio profile; every `None` follows the global setting.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct ChannelAudioProfile {
    pub music_quality: Option<bool>,
    pub low_latency: Option<bool>,
    /// 16 … 510 kbit/s; 510 is "Max".
    pub bitrate_kbps: Option<u32>,
}

/// The channel profile in effect: the user is in that channel of the connected server.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct ActiveAudioProfile {
    pub channel_id: u32,
    pub profile: ChannelAudioProfile,
}

/// One change of the voice quality.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum VoiceQualityChange {
    /// `None` is "Max".
    Bitrate {
        kbps: Option<u32>,
    },
    MusicQuality {
        on: bool,
    },
    LowLatency {
        on: bool,
    },
}

/// Live figures of the voice connection for the voice quality panel and "Sending now".
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct VoiceLink {
    /// Smoothed ping; `None` until measured and while the voice goes through TCP.
    pub ping_ms: Option<u32>,
    /// Recent packet loss in per mille (0–1000).
    pub loss_permille: u16,
    /// The bitrate the encoder sends right now, after the caps and the automatic lowering on
    /// loss; 0 without voice on the server.
    pub send_bitrate_kbps: u32,
    /// The server's bandwidth limit per user, if it announced one.
    pub server_limit_kbps: Option<u32>,
    /// Estimated bandwidth of the voice including the packet headers, in kbit/s: the figure the
    /// server limit covers.
    pub bandwidth_kbps: u32,
    /// `bandwidth_kbps` in per mille of the server limit (above 1000 when over it); `None`
    /// without a limit.
    pub bandwidth_permille: Option<u32>,
}

#[uniffi::export]
impl MumcordEngine {
    /// Saves the noise suppression level and applies it at once, also while the microphone is
    /// on.
    pub async fn set_noise_suppression(&self, level: NoiseSuppression) -> Result<(), BridgeError> {
        self.update_voice(move |settings| {
            store_noise_suppression(settings, level);
            Ok(())
        })
        .await
    }

    /// Changes a value of Settings → Voice: always the global setting, also while a channel
    /// profile overrides it. Applied at once; a profile in effect keeps winning. Fails with
    /// `InvalidInput` for a bitrate outside 16 … 510 kbit/s.
    pub async fn set_voice_quality(&self, change: VoiceQualityChange) -> Result<(), BridgeError> {
        check_change(change)?;
        self.update_voice(move |settings| {
            apply_global(settings, change);
            Ok(())
        })
        .await
    }

    /// Changes a value as the voice quality panel shows it: a value the channel profile in
    /// effect sets is changed in that profile, any other in the global settings (desktop
    /// `routePatch`). Fails with `InvalidInput` for a bitrate outside 16 … 510 kbit/s.
    pub async fn adjust_voice_quality(
        &self,
        change: VoiceQualityChange,
    ) -> Result<(), BridgeError> {
        check_change(change)?;
        let engine = self.engine.clone();
        let active = self
            .engine
            .active_audio_profile()
            .filter(|a| Some(a.server_id) == self.connected().ok());
        match active.and_then(|a| routed_profile(a.profile, change).map(|p| (a, p))) {
            Some((active, profile)) => {
                self.run(async move {
                    engine.channel_audio_profile_set(
                        active.server_id,
                        active.channel_id,
                        Some(profile),
                    )?;
                    Ok(())
                })
                .await
            }
            None => self.set_voice_quality(change).await,
        }
    }

    /// The audio profile of a channel of the connected server; `None` when it has none. Fails
    /// with `NotConnected` without a connection.
    pub async fn channel_audio_profile(
        &self,
        channel_id: u32,
    ) -> Result<Option<ChannelAudioProfile>, BridgeError> {
        let (engine, server) = (self.engine.clone(), self.connected()?);
        self.run(async move {
            Ok(engine
                .channel_audio_profiles(server)?
                .into_iter()
                .find(|view| view.channel_id == channel_id)
                .map(|view| profile(view.profile)))
        })
        .await
    }

    /// Saves the audio profile of a channel of the connected server, or removes it with `None`
    /// ("Remove profile"). It applies whenever the user is in that channel, at once when they
    /// are in it now, and only on this phone. Fails with `InvalidInput` for a bitrate outside
    /// 16 … 510 kbit/s or an unknown channel, `NotConnected` without a connection.
    pub async fn set_channel_audio_profile(
        &self,
        channel_id: u32,
        profile: Option<ChannelAudioProfile>,
    ) -> Result<(), BridgeError> {
        if let Some(kbps) = profile.and_then(|p| p.bitrate_kbps) {
            check_bitrate(kbps)?;
        }
        let (engine, server) = (self.engine.clone(), self.connected()?);
        self.run(async move {
            engine.channel_audio_profile_set(server, channel_id, profile.map(store_profile))?;
            Ok(())
        })
        .await
    }

    /// The live figures of the voice connection; `None` without a connection.
    pub async fn voice_link(&self) -> Result<Option<VoiceLink>, BridgeError> {
        let Ok(server) = self.connected() else {
            return Ok(None);
        };
        let engine = self.engine.clone();
        self.run(async move {
            let Some(stats) = engine.connection_stats(server) else {
                return Ok(None);
            };
            let low_latency =
                effective(&engine.settings()?, active_profile(&engine, Some(server))).low_latency;
            Ok(Some(voice_link(&stats, low_latency)))
        })
        .await
    }
}

impl MumcordEngine {
    fn connected(&self) -> Result<ServerId, BridgeError> {
        connected_server(&self.connection)
    }

    /// Changes the stored settings under the settings gate; the engine applies them at once.
    async fn update_voice(
        &self,
        change: impl FnOnce(&mut Settings) -> Result<(), BridgeError> + Send + 'static,
    ) -> Result<(), BridgeError> {
        let (engine, gate) = (self.engine.clone(), self.saved.gate.clone());
        self.run(async move {
            let _gate = gate.lock().await;
            let mut settings = engine.settings()?;
            change(&mut settings)?;
            engine.update_settings(settings).await?;
            Ok(())
        })
        .await
    }
}

/// The profile in effect on `server`, if any.
pub(crate) fn active_profile(
    engine: &Engine,
    server: Option<ServerId>,
) -> Option<ActiveAudioProfile> {
    engine
        .active_audio_profile()
        .filter(|active| Some(active.server_id) == server)
        .map(active)
}

fn active(view: EngineActive) -> ActiveAudioProfile {
    ActiveAudioProfile {
        channel_id: view.channel_id,
        profile: profile(view.profile),
    }
}

pub(crate) fn noise_suppression(settings: &Settings) -> NoiseSuppression {
    if !settings.noise_suppression {
        return NoiseSuppression::Off;
    }
    match settings.noise_suppression_backend {
        NoiseBackend::Light => NoiseSuppression::Light,
        NoiseBackend::Standard => NoiseSuppression::Standard,
        NoiseBackend::Advanced => NoiseSuppression::Advanced,
    }
}

/// "Off" keeps the chosen suppressor, as the desktop's switch does, so switching back on
/// returns to it.
fn store_noise_suppression(settings: &mut Settings, level: NoiseSuppression) {
    settings.noise_suppression = level != NoiseSuppression::Off;
    settings.noise_suppression_backend = match level {
        NoiseSuppression::Off => settings.noise_suppression_backend,
        NoiseSuppression::Light => NoiseBackend::Light,
        NoiseSuppression::Standard => NoiseBackend::Standard,
        NoiseSuppression::Advanced => NoiseBackend::Advanced,
    };
}

pub(crate) fn global(settings: &Settings) -> VoiceQualitySettings {
    VoiceQualitySettings {
        music_quality: settings.music_quality,
        low_latency: settings.low_latency,
        bitrate_kbps: settings.bitrate_kbps,
    }
}

/// What the audio runs with: every value the profile sets wins (channel > global, desktop
/// FR-3.63).
pub(crate) fn effective(
    settings: &Settings,
    active: Option<ActiveAudioProfile>,
) -> VoiceQualitySettings {
    let global = global(settings);
    let Some(ActiveAudioProfile { profile, .. }) = active else {
        return global;
    };
    VoiceQualitySettings {
        music_quality: profile.music_quality.unwrap_or(global.music_quality),
        low_latency: profile.low_latency.unwrap_or(global.low_latency),
        bitrate_kbps: profile.bitrate_kbps.or(global.bitrate_kbps),
    }
}

fn apply_global(settings: &mut Settings, change: VoiceQualityChange) {
    match change {
        VoiceQualityChange::Bitrate { kbps } => settings.bitrate_kbps = kbps,
        VoiceQualityChange::MusicQuality { on } => settings.music_quality = on,
        VoiceQualityChange::LowLatency { on } => settings.low_latency = on,
    }
}

/// The profile with the change, when the profile sets that value; `None` when the change belongs
/// to the global settings. "Max" is the highest cap a profile can hold; the server limit still
/// wins.
fn routed_profile(profile: StoreProfile, change: VoiceQualityChange) -> Option<StoreProfile> {
    match change {
        VoiceQualityChange::Bitrate { kbps } => profile.bitrate_kbps.map(|_| StoreProfile {
            bitrate_kbps: Some(kbps.unwrap_or(BITRATE_OPUS_MAX_KBPS)),
            ..profile
        }),
        VoiceQualityChange::MusicQuality { on } => profile.music_quality.map(|_| StoreProfile {
            music_quality: Some(on),
            ..profile
        }),
        VoiceQualityChange::LowLatency { on } => profile.low_latency.map(|_| StoreProfile {
            low_latency: Some(on),
            ..profile
        }),
    }
}

fn check_change(change: VoiceQualityChange) -> Result<(), BridgeError> {
    match change {
        VoiceQualityChange::Bitrate { kbps: Some(kbps) } => check_bitrate(kbps),
        _ => Ok(()),
    }
}

fn check_bitrate(kbps: u32) -> Result<(), BridgeError> {
    if (BITRATE_MIN_KBPS..=BITRATE_OPUS_MAX_KBPS).contains(&kbps) {
        Ok(())
    } else {
        Err(BridgeError::invalid("bitrate must be 16–510 kbit/s"))
    }
}

fn profile(profile: StoreProfile) -> ChannelAudioProfile {
    ChannelAudioProfile {
        music_quality: profile.music_quality,
        low_latency: profile.low_latency,
        bitrate_kbps: profile.bitrate_kbps,
    }
}

fn store_profile(profile: ChannelAudioProfile) -> StoreProfile {
    StoreProfile {
        music_quality: profile.music_quality,
        low_latency: profile.low_latency,
        bitrate_kbps: profile.bitrate_kbps,
    }
}

/// Header bytes per second of the voice packets in kbit/s, as the desktop estimates them
/// (`network_overhead_bps` of the codec): IP (20), UDP (8), the Mumble audio header (4 + 1 + 2)
/// and one byte per 10 ms frame; a TCP tunnel adds 12 bytes of framing.
fn overhead_kbps(frames_per_packet: u32, tunnelled: bool) -> f64 {
    let bytes = 20 + 8 + 4 + 1 + 2 + frames_per_packet + if tunnelled { 12 } else { 0 };
    f64::from(bytes * 800) / f64::from(frames_per_packet) / 1000.0
}

fn voice_link(stats: &ConnectionStatsView, low_latency: bool) -> VoiceLink {
    let tunnelled = stats.transport == Some(VoiceTransportKind::Tcp);
    // Two 10 ms frames per packet, one in low-latency mode.
    let frames = if low_latency { 1 } else { 2 };
    let send = stats.send_bitrate_bps / 1000;
    let bandwidth = f64::from(stats.send_bitrate_bps) / 1000.0 + overhead_kbps(frames, tunnelled);
    let limit = stats
        .server_max_bandwidth_bps
        .filter(|&bps| bps > 0)
        .map(|bps| bps / 1000);
    VoiceLink {
        ping_ms: stats.rtt_ms.map(|ms| ms.round().max(0.0) as u32),
        loss_permille: (stats.loss_percent.clamp(0.0, 100.0) * 10.0).round() as u16,
        send_bitrate_kbps: send,
        server_limit_kbps: limit,
        bandwidth_kbps: bandwidth.round() as u32,
        bandwidth_permille: limit
            .filter(|&kbps| kbps > 0)
            .map(|kbps| (bandwidth / f64::from(kbps) * 1000.0).round() as u32),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stats(send_bps: u32, limit_bps: Option<u32>, tcp: bool) -> ConnectionStatsView {
        ConnectionStatsView {
            transport: Some(if tcp {
                VoiceTransportKind::Tcp
            } else {
                VoiceTransportKind::Udp
            }),
            rtt_ms: Some(23.6),
            loss_percent: 1.25,
            send_bitrate_bps: send_bps,
            server_max_bandwidth_bps: limit_bps,
            packets_sent: 0,
            packets_received: 0,
            audio: None,
            latency: None,
        }
    }

    #[test]
    fn the_level_maps_to_the_switch_and_the_suppressor() {
        let mut settings = Settings::default();
        assert_eq!(noise_suppression(&settings), NoiseSuppression::Standard);
        for level in [
            NoiseSuppression::Light,
            NoiseSuppression::Advanced,
            NoiseSuppression::Off,
            NoiseSuppression::Standard,
        ] {
            store_noise_suppression(&mut settings, level);
            assert_eq!(noise_suppression(&settings), level);
        }
        store_noise_suppression(&mut settings, NoiseSuppression::Advanced);
        store_noise_suppression(&mut settings, NoiseSuppression::Off);
        assert!(!settings.noise_suppression);
        assert_eq!(
            settings.noise_suppression_backend,
            NoiseBackend::Advanced,
            "off keeps the suppressor for switching back on"
        );
    }

    #[test]
    fn the_defaults_are_the_desktops() {
        let quality = global(&Settings::default());
        assert_eq!(
            quality,
            VoiceQualitySettings {
                music_quality: false,
                low_latency: false,
                bitrate_kbps: Some(96),
            }
        );
    }

    #[test]
    fn a_profile_wins_where_it_sets_a_value() {
        let settings = Settings {
            music_quality: true,
            bitrate_kbps: Some(64),
            ..Settings::default()
        };
        let jam = ActiveAudioProfile {
            channel_id: 3,
            profile: ChannelAudioProfile {
                music_quality: None,
                low_latency: Some(true),
                bitrate_kbps: Some(200),
            },
        };
        assert_eq!(
            effective(&settings, Some(jam)),
            VoiceQualitySettings {
                music_quality: true,
                low_latency: true,
                bitrate_kbps: Some(200),
            }
        );
        assert_eq!(effective(&settings, None), global(&settings));
    }

    #[test]
    fn a_change_goes_to_the_profile_only_where_it_sets_the_value() {
        let music = StoreProfile {
            music_quality: Some(true),
            low_latency: None,
            bitrate_kbps: Some(256),
        };
        assert_eq!(
            routed_profile(music, VoiceQualityChange::MusicQuality { on: false }),
            Some(StoreProfile {
                music_quality: Some(false),
                ..music
            })
        );
        assert_eq!(
            routed_profile(music, VoiceQualityChange::LowLatency { on: true }),
            None,
            "low latency follows the global setting in this profile"
        );
        assert_eq!(
            routed_profile(music, VoiceQualityChange::Bitrate { kbps: None }),
            Some(StoreProfile {
                bitrate_kbps: Some(BITRATE_OPUS_MAX_KBPS),
                ..music
            }),
            "Max in a profile is the highest cap"
        );
        assert_eq!(
            routed_profile(
                StoreProfile::default(),
                VoiceQualityChange::Bitrate { kbps: Some(40) }
            ),
            None
        );
    }

    #[test]
    fn global_changes_and_their_bounds() {
        let mut settings = Settings::default();
        apply_global(&mut settings, VoiceQualityChange::Bitrate { kbps: None });
        apply_global(&mut settings, VoiceQualityChange::MusicQuality { on: true });
        apply_global(&mut settings, VoiceQualityChange::LowLatency { on: true });
        assert_eq!(
            global(&settings),
            VoiceQualitySettings {
                music_quality: true,
                low_latency: true,
                bitrate_kbps: None,
            }
        );
        for kbps in [16, 96, 510] {
            assert!(check_change(VoiceQualityChange::Bitrate { kbps: Some(kbps) }).is_ok());
        }
        for kbps in [0, 15, 511] {
            assert!(matches!(
                check_change(VoiceQualityChange::Bitrate { kbps: Some(kbps) }),
                Err(BridgeError::InvalidInput { .. })
            ));
        }
        assert!(check_change(VoiceQualityChange::Bitrate { kbps: None }).is_ok());
    }

    #[test]
    fn the_bandwidth_adds_the_headers_of_the_packet_length() {
        // 72 kbit/s in 20 ms packets: 37 header bytes 50 times a second, 14.8 kbit/s.
        let link = voice_link(&stats(72_000, Some(128_000), false), false);
        assert_eq!(link.send_bitrate_kbps, 72);
        assert_eq!(link.bandwidth_kbps, 87);
        assert_eq!(link.server_limit_kbps, Some(128));
        assert_eq!(link.bandwidth_permille, Some(678));
        assert_eq!(link.ping_ms, Some(24));
        assert_eq!(link.loss_permille, 13);
        // 10 ms packets carry their headers twice as often; a TCP tunnel adds its framing.
        let low = voice_link(&stats(72_000, Some(128_000), false), true);
        assert_eq!(low.bandwidth_kbps, 101);
        let tcp = voice_link(&stats(72_000, None, true), false);
        assert_eq!(tcp.bandwidth_kbps, 92);
        assert_eq!(tcp.bandwidth_permille, None);
    }
}
