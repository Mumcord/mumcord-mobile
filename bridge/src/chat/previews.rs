// SPDX-License-Identifier: AGPL-3.0-only

//! Link previews in chat (FR-5.139 … FR-5.141; desktop Spec 01 FR-1.49, FR-1.50): the engine
//! fetches and caches them, the bridge hands them on as plain text and checked images.

use mumcord_engine::{LinkPreview as EnginePreview, MusicService, VideoProvider};

use super::images;
use super::types::{LinkPreview, PreviewPlayer};

/// Longest texts a card shows, in characters; the rest is cut. The engine's metadata is plain
/// text already; these keep a hostile page from filling the screen.
const MAX_SITE: usize = 100;
const MAX_TITLE: usize = 300;
const MAX_DESCRIPTION: usize = 600;
const MAX_BY: usize = 100;

/// Plain text for a card: control characters (line breaks included) become spaces, runs of
/// white space one space, at most `max` characters; `None` when nothing is left.
pub(crate) fn plain(text: Option<&str>, max: usize) -> Option<String> {
    let words: Vec<&str> = text?
        .split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|word| !word.is_empty())
        .collect();
    let joined = words.join(" ");
    let cut: String = joined.chars().take(max).collect();
    (!cut.is_empty()).then_some(cut)
}

fn video_service(provider: &VideoProvider) -> &'static str {
    match provider {
        VideoProvider::Youtube => "YouTube",
        VideoProvider::Twitch => "Twitch",
    }
}

fn music_service(service: &MusicService) -> Option<&'static str> {
    match service {
        MusicService::Spotify => Some("Spotify"),
        MusicService::Soundcloud => Some("SoundCloud"),
        MusicService::YoutubeMusic => Some("YouTube Music"),
        MusicService::AppleMusic => Some("Apple Music"),
        MusicService::Tidal => Some("TIDAL"),
        MusicService::Deezer => Some("Deezer"),
        MusicService::Bandcamp => Some("Bandcamp"),
        MusicService::Other => None,
    }
}

/// The card of `preview`, or `None` when the link serves an image or an audio file: the phone
/// shows image links inline by their address already and has no audio player.
pub(crate) fn card(preview: EnginePreview, host: String) -> Option<LinkPreview> {
    if preview.image_link || preview.audio_link {
        return None;
    }
    let player = if let Some(video) = &preview.video {
        Some(PreviewPlayer {
            service: Some(video_service(&video.provider).to_owned()),
            by: plain(video.channel.as_deref(), MAX_BY),
            playable: true,
        })
    } else {
        preview.music.as_ref().map(|music| PreviewPlayer {
            service: music_service(&music.service).map(str::to_owned),
            by: plain(music.artist.as_deref(), MAX_BY),
            playable: music.player_url.is_some(),
        })
    };
    let card = LinkPreview {
        url: preview.url,
        host,
        site_name: plain(preview.site_name.as_deref(), MAX_SITE),
        title: plain(preview.title.as_deref(), MAX_TITLE),
        description: plain(preview.description.as_deref(), MAX_DESCRIPTION),
        image: preview
            .image
            .as_deref()
            .and_then(|image| images::from_data_url(image).ok()),
        player,
    };
    // A card without anything to show is no card (the desktop shows none either).
    let empty = card.title.is_none() && card.description.is_none() && card.image.is_none();
    (!empty || card.player.is_some()).then_some(card)
}

#[cfg(test)]
mod tests {
    use mumcord_engine::{MusicEmbed, MusicKind, VideoEmbed};

    use super::*;

    fn page() -> EnginePreview {
        EnginePreview {
            url: "https://example.org/a".into(),
            site_name: Some("Example".into()),
            title: Some("A\npage\u{0007}  title".into()),
            description: None,
            image: None,
            video: None,
            music: None,
            image_link: false,
            audio_link: false,
        }
    }

    #[test]
    fn texts_become_one_short_plain_line() {
        assert_eq!(
            plain(Some(" a\n\tb \u{202e}c "), 10).as_deref(),
            Some("a b \u{202e}c")
        );
        assert_eq!(plain(Some("abcdef"), 3).as_deref(), Some("abc"));
        assert_eq!(plain(Some(" \n "), 3), None);
        assert_eq!(plain(None, 3), None);
    }

    #[test]
    fn a_page_gets_a_card_with_its_cleaned_texts() {
        let card = card(page(), "example.org".into()).expect("card");
        assert_eq!(card.title.as_deref(), Some("A page title"));
        assert_eq!(card.site_name.as_deref(), Some("Example"));
        assert_eq!(card.host, "example.org");
        assert_eq!(card.player, None);
    }

    #[test]
    fn image_and_audio_links_and_empty_pages_get_no_card() {
        let mut image = page();
        image.image_link = true;
        assert_eq!(card(image, "example.org".into()), None);
        let mut audio = page();
        audio.audio_link = true;
        assert_eq!(card(audio, "example.org".into()), None);
        let mut empty = page();
        empty.title = None;
        assert_eq!(card(empty, "example.org".into()), None);
    }

    #[test]
    fn videos_and_music_get_a_player_that_names_the_service() {
        let mut video = page();
        video.video = Some(VideoEmbed {
            provider: VideoProvider::Youtube,
            player_url: "https://www.youtube-nocookie.com/embed/x".into(),
            channel: Some("Channel".into()),
        });
        let player = card(video, "youtube.com".into()).and_then(|c| c.player);
        assert_eq!(
            player,
            Some(PreviewPlayer {
                service: Some("YouTube".into()),
                by: Some("Channel".into()),
                playable: true,
            })
        );
        let mut music = page();
        music.music = Some(MusicEmbed {
            service: MusicService::Spotify,
            kind: MusicKind::Track,
            player_url: Some("https://open.spotify.com/embed/track/x".into()),
            artist: Some("Artist".into()),
        });
        let player = card(music, "open.spotify.com".into()).and_then(|c| c.player);
        assert_eq!(player.and_then(|p| p.by).as_deref(), Some("Artist"));
    }
}
