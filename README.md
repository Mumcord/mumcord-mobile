<p align="center">
  <img src="docs/store/google-play/feature-graphic.png" alt="Mumcord: voice chat for any Mumble server. Free and open source, for phones and tablets" width="100%" />
</p>

<p align="center">
  <a href="https://github.com/Mumcord/mumcord-mobile/releases/latest"><img src="https://img.shields.io/github/v/release/Mumcord/mumcord-mobile?label=release&color=8b6cff" alt="Latest release" /></a>
  <a href="https://github.com/Mumcord/mumcord-mobile/actions/workflows/ci-android.yml"><img src="https://img.shields.io/github/actions/workflow/status/Mumcord/mumcord-mobile/ci-android.yml?branch=main&label=CI%20Android" alt="CI Android status" /></a>
  <a href="https://github.com/Mumcord/mumcord-mobile/actions/workflows/ci-ios.yml"><img src="https://img.shields.io/github/actions/workflow/status/Mumcord/mumcord-mobile/ci-ios.yml?branch=main&label=CI%20iOS" alt="CI iOS status" /></a>
  <a href="https://github.com/Mumcord/mumcord-mobile/actions/workflows/ci-rust.yml"><img src="https://img.shields.io/github/actions/workflow/status/Mumcord/mumcord-mobile/ci-rust.yml?branch=main&label=CI%20Rust" alt="CI Rust status" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-AGPL--3.0-blue" alt="Licence: AGPL-3.0" /></a>
  <img src="https://img.shields.io/badge/platforms-Android%2012%2B%20%7C%20iOS%2017%2B-555" alt="Platforms: Android 12 and newer, iPhone and iPad with iOS 17 and newer" />
</p>

<p align="center">
  <b>Mumcord on your phone. Channels, voice, chat and streams like you know them from the desktop, except it fits in your pocket.</b><br />
  <a href="https://mumcord.app/en/mobile">Website</a> ·
  <a href="#download">Download</a> ·
  <a href="https://github.com/Mumcord/mumcord-mobile/wiki">Wiki</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://github.com/Mumcord/mumcord">Desktop app</a>
</p>

<p align="center">
  <img src="docs/store/google-play/phone-01-channels.png" alt="Channel tree with the voice bar: a tap means join, whoever's talking gets a ring (dark theme, Android)" width="17.5%" />
  <img src="docs/store/google-play/phone-02-hold-to-talk.png" alt="Voice view with the big hold-to-talk button (dark theme, Android)" width="17.5%" />
  <img src="docs/store/google-play/phone-03-chat.png" alt="Channel chat with a reply, a mention, an image and a link (light theme, Android)" width="17.5%" />
  <img src="docs/store/app-store/ipad-01-two-columns.png" alt="Two columns on the iPad: channels and the voice bar on the left, chat on the right" width="41.5%" />
</p>

Mumcord Mobile is a proper app for Android and iOS, built natively on both. It speaks the Mumble protocol, so you connect to plain standard Mumble servers and nothing changes on the server. Inside is the same Rust engine as in the [Mumcord desktop app](https://github.com/Mumcord/mumcord). It's free and open source under AGPL-3.0, too.

## What it does

**Your servers, your channels.** The server list shows right away how many people are online and what the latency is. New servers are in the public list. In the channel tree a tap means join, and whoever's talking gets a ring. Tap a person and you set their volume just for you.

**Hold to talk.** Push-to-talk is one big button you hold down. With voice activity the mic opens when you speak, and "Always on" sends everything until you mute yourself. Noise suppression works like on the desktop. With a headset connected the sound goes there, otherwise you pick loudspeaker or earpiece. You can whisper to people and shout into a channel too.

**Phone in your pocket.** Voice keeps running when the app is in the background or the screen is locked. The phone treats the session like a call, on Android with a notification for mute, deafen and leave. Take a real phone call and you're muted and deafened until it's over. When the network switches between Wi-Fi and mobile data you land in the same channel again, and mobile data has switches of its own.

**Chat and private messages.** Channel chat does replies, mentions, images and GIFs from your favourites, and you can edit or delete your own messages. Private conversations get a tab of their own, with message requests and blocking. Your phone notifies you about private messages and mentions for as long as you're connected.

**Watch streams, share your camera.** When someone in the channel shares a screen or a camera, a live tile shows up under their name. It goes full screen too, or into a small window that floats above chat and channels. Your own camera shows you a preview first, before anything is sent.

**Bring your identity along.** Your certificate is how servers recognise you. In the desktop app (0.10.0 or newer), "Send to your phone…" shows a few QR codes and an 8-digit code; the phone scans them and your name, friends and permissions stay as they are. Nothing goes over the network, and saved passwords are never included. It works without a desktop too: create a new identity on the phone, or import a `.p12` file.

**Also in there.** Two columns on tablets and the iPad. Light, dark or colourful, with the built-in themes and theme codes from the desktop. Moderation (move, server mute, kick and ban, but only where the server lets you) and an activity log. TalkBack and VoiceOver, and text that grows with the size you've set in the system. The 37 languages of the desktop app.

<details>
<summary><b>The full list for 0.1.0</b></summary>

- **Servers:** a server list with the people online and the latency, add, edit and remove servers, a browser for the public Mumble server list (loaded only when you open it), `mumble://` links (the app asks before it connects), channel passwords, and clear warnings when a server certificate is unknown or has changed.
- **Voice:** push-to-talk, voice activity or "Always on", mute and deafen, a voice bar on every tab and a full voice view, noise suppression, per-person volume, and whisper to a person or shout to a channel. Headsets are used automatically, with a loudspeaker or earpiece choice.
- **Background and calls:** voice keeps running with a locked screen, shown as a call (Android: a notification with Mute, Deafen and Leave; iOS: the system's call screen). A phone call mutes and deafens you and restores your state afterwards. The app reconnects when the phone switches between Wi-Fi and mobile data. Optionally it disconnects after 30 minutes alone in a channel.
- **Chat and messages:** channel chat with replies, mentions, links, images and GIFs, editing and deleting your own messages, private conversations, message requests, blocking, and notifications for private messages and mentions.
- **Identities:** create an identity, import a `.p12` file, export a password-protected backup, or receive your identity and server list from the desktop app by scanning QR codes.
- **Streams and camera:** watch screen shares and cameras of the people in your channel (live tile, full screen, floating mini window, and picture-in-picture on Android), and share your phone camera after a private preview.
- **Profile, themes and languages:** your comment and avatar, dark, light or system appearance with built-in themes and theme codes from the desktop app, and the 37 languages of the desktop app (texts that only the phone app has are in English and German so far).
- **Moderation:** move people, server mute, kick and ban with the same rules as the desktop app.
- **Activity log:** who joined, moved, left or started a screen share, by day, with filters.
- **Tablet:** a two-column layout with channels and chat side by side on wide windows, on Android tablets and the iPad.
- **Accessibility:** TalkBack and VoiceOver, large touch areas, and layouts that follow the system font size.
- **Crash reports and updates:** opt-in crash reports, and a daily check for a new version that only tells you about it.

What iOS does not have yet is listed in the [iOS backlog](docs/ios-backlog.md), for example the system's picture-in-picture window for streams.

</details>

## Download

| | Where | |
| --- | --- | --- |
| **Android** 12 and newer | [Get it on Google Play](https://play.google.com/store/apps/details?id=app.mumcord.mobile) | |
| **iPhone and iPad**, iOS 17 and newer | [TestFlight](https://testflight.apple.com/join/nXS15tyr) | Install Apple's TestFlight app, then open the link on the iPhone or iPad |
| **Android** 12 and newer, 64-bit ARM phones and tablets | Signed APK: [download v0.1.0](https://github.com/Mumcord/mumcord-mobile/releases/download/v0.1.0/mumcord-mobile-0.1.0-arm64.apk) or the newest from the [releases page](https://github.com/Mumcord/mumcord-mobile/releases/latest) | Check it with `SHA256SUMS`, then open it on the phone and allow the installation when Android asks |
| **App Store** | Coming later | |

To check the APK on a computer, download `mumcord-mobile-<version>-arm64.apk` and `SHA256SUMS` into one folder and run `sha256sum --check --ignore-missing SHA256SUMS`; it must say `OK`. When a new version is out, the app tells you and opens the download. It checks once a day at most, and you can switch that off in Settings. It never downloads or installs anything by itself, and installing a new APK over the old one keeps your servers and settings.

Step by step, with the first start: [Getting started](https://github.com/Mumcord/mumcord-mobile/wiki/Getting-started) in the wiki.

## Works with any standard Mumble server

Mumcord Mobile is a client only. It connects to unmodified Mumble servers (murmur / mumble-server): no plugins, no companion service, no config changes. Servers see it as `Mumcord Mobile` with its version. People on the official Mumble client or on the Mumcord desktop app sit in the same channels as you, and Mumcord-only features stay invisible to people on the official client.

Mumcord is compatible with Mumble but **not affiliated with or endorsed by the Mumble project**.

## Privacy

There's no Mumcord account, no ads, no tracking and no analytics. The app talks to the Mumble servers you choose, TLS is always on, and unknown or changed server certificates are shown to you, never accepted silently. Your identity stays on the phone in its secure storage and is left out of backups. Crash reports are only sent if you tap "Send report", after you've seen exactly what's in them. Streams can use a direct connection that shows your IP address to the other person, so the app asks first. Everything in detail: [privacy policy for Mumcord Mobile](https://mumcord.app/en/privacy#mobile).

## Documentation

- [Wiki](https://github.com/Mumcord/mumcord-mobile/wiki): getting started, connecting to a server, identities, talk modes, privacy, FAQ and troubleshooting
- [docs/development.md](docs/development.md): setup, daily commands, translations, end-to-end tests, the engine pin and the iOS build
- [docs/acceptance.md](docs/acceptance.md): how each acceptance criterion is checked
- [docs/device-checklist.md](docs/device-checklist.md): what to check by hand on real phones before each release
- [docs/ios-backlog.md](docs/ios-backlog.md): what the iOS app still lacks compared with Android
- [RELEASING.md](RELEASING.md): APK, Google Play bundle and TestFlight releases
- [CHANGELOG.md](CHANGELOG.md): what each release added

## Building from source

Android builds on Linux or a Mac: `scripts/setup-android.sh` fetches its own JDK 21, the Android SDK, NDK and emulator, and needs no `sudo`. iOS builds need a Mac with Xcode 26 and XcodeGen. Everything, from the one-time setup to the emulator, the simulator and the end-to-end tests, is in [docs/development.md](docs/development.md).

The desktop repository [Mumcord/mumcord](https://github.com/Mumcord/mumcord) owns the engine. This repository pulls it in as a library pinned to an exact commit or release tag in `engine.lock.toml`; engine changes land there first. The specification is `specs/05-mobile-app-specification.md` in that repository.

<details>
<summary><b>Repository layout and tests</b></summary>

| Path | Content |
|---|---|
| `bridge/` | Rust crate `mumcord-mobile-bridge` (UniFFI), with Kotlin and Swift bindings |
| `android/` | Gradle project: `app/`, `engine/`, `platform/` (Kotlin, Jetpack Compose) |
| `ios/` | XcodeGen project, SwiftUI app, platform code |
| `design/` | Theme tokens, fonts and the app icon from the desktop app |
| `i18n/` | Translation conversion from the desktop files, and the texts only the phone app has |
| `e2e/` | Emulator and simulator tests |
| `scripts/` | Setup, build, release and store-graphics scripts |
| `docs/` | Development guide, acceptance, device checklist, iOS backlog, screenshots, store listings |

- CI builds and tests Android, iOS and the Rust bridge for every pull request that touches them, and again on `main`.
- End-to-end tests run the real app in an emulator against a local Mumble test server (`e2e/run.sh`, see "End-to-end tests" in [docs/development.md](docs/development.md)). Never test against public servers.
- [docs/device-checklist.md](docs/device-checklist.md) covers what only a real phone can show: real sound, headsets, phone calls, the camera and battery use.

</details>

## Contributing

Bug reports and ideas are welcome as [issues](https://github.com/Mumcord/mumcord-mobile/issues). Please say which phone, system version and app version you use (More → About Mumcord), and attach a crash report if the app closed.

**Translations** come from the desktop app: a text that says the same in English on the desktop and on the phone takes the desktop's translations, so translating Mumcord for the desktop also translates most of this app. The few texts only the phone app has are in `i18n/mobile/<language>.json`; how they're generated is under "Translations" in [docs/development.md](docs/development.md).

For code, read [docs/development.md](docs/development.md) first. Commits follow Conventional Commits, every user-visible change gets a line in [CHANGELOG.md](CHANGELOG.md), and new source files start with an SPDX licence header.

## Licence

Mumcord Mobile is licensed under the [GNU AGPL v3 only](LICENSE). Third-party licences are listed in [`THIRD_PARTY_NOTICES`](THIRD_PARTY_NOTICES), and each release carries the complete lists for Android and iOS.

More Mumcord: [the desktop app](https://github.com/Mumcord/mumcord) for Windows, macOS, Linux and FreeBSD · [mumcord.app](https://mumcord.app)
