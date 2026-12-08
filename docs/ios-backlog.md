# iOS backlog

iOS work is paused since 2026-11-15 so that Android can be finished first. This file lists
everything the iOS app still needs to reach the same state as Android, plus the open points
found while building iOS so far. Task numbers refer to `specs/05-mobile-app-tasks.md` in the
Mumcord repository; FR and AC numbers to `specs/05-mobile-app-specification.md` there.

The general rule for every item: the Android implementation is the reference. Read its commit,
mirror the rules, states and wording (UI texts copied verbatim), and list any intended
difference in the pull request.

## Why iOS is slower to build

- iOS can only be built and tested on a Mac. The development machine runs Linux, so every iOS
  change is checked by GitHub's macOS runners: about 20–40 minutes per round plus queue time.
- Speeding this up needs a Mac: either a self-hosted GitHub runner on an own Mac or a rented
  cloud Mac. With that, iOS checks take minutes and two iOS tasks can run side by side.

## State when paused

Built on iOS and green in CI: server list and connecting (phase 2 without public servers),
voice (phase 3), background voice as a CallKit call with fallback and the "session ended"
notice (4.5 first half), audio output choice and headset handling, network changes, mobile
data switches and idle disconnect with the minimal Settings screen (4.5 second half), channel
chat (5.4 first half), Messages tab with message requests, blocking and notifications (5.4
second half), app icon.

Identities and "Scan from desktop app" (6.5): built and pushed (commits `1666543`, `bb58722`,
`32e72eb`); see the last CI iOS run on `feat/first-version` for its final state.

Moderation in the person sheet (the moderation part of 8.6, mirroring Android commit `1218b43`):
built on a Mac and checked in the simulator against the fake engine. The "Moderation" section
with Move to channel…, Server mute, Kick… and Ban…, each only with the server's right; the
channel picker, the kick question and the ban sheet with the server's default ban and the
"changed meanwhile" conflict. Unit tests `ModerationTests` and `AppModelModerationTests`, UI
tests `ModerationFlowUITests`, screenshots `ios-moderation-*`. A debug build started with
`-mumcordBanSeconds <seconds>` bans for that long instead of the chosen length, for the
end-to-end test that is still open (task 10.4).

More tab, activity log and settings (8.6, the scope of the Android task 8.5): built after the
pause, mirroring Android commit `fcceffa`. More has Activity (with a count of new entries),
Identities, Blocked people, Settings and Disconnect; the activity log has the days, the filters
All, Joins and Streams and its empty states; Settings have Voice, Mobile data, Battery,
Notifications (with "Show sender only", which left More) and Chat. Differences from Android:
"Default audio output" is hidden while a wired headset is plugged in, because iOS then does not
offer the earpiece; the whole settings do not fit one picture, so the screenshots show them in
two parts.

Profile, appearance and themes (the profile and theme part of 8.6, mirroring Android commit
`4d3e6d3`): built and checked in the simulator against the fake engine. More shows the own
profile with "Edit profile" and a Themes row with the app theme's name; Edit profile has the
picture (choose, take, remove), the name that is set per server, the comment with the server's
limit and its counter, "How others see you", and Save, which sends only what changed (the picture
first; a saved picture is not sent again after a failed comment). Every chosen or taken picture
is decoded upright and written again as a PNG with nothing but its pixels, at most 512 pixels on
its longest edge (`avatarImage`), so no location or camera data leaves the phone. Themes has
System, Dark and Light, the built-in themes and the user's own, "Paste theme code" with the
engine's preview in both versions and "Apply theme", and on a long press (or VoiceOver's actions)
Share through the system's share sheet and Delete for an own theme. The edit-server form picks the
server's theme. The app's colours come from one place (`AppThemeHost` on the app's root, fed by
`AppThemeController`), so every screen switches at once, to the server's own theme while it is
shown; the built-in Mumcord theme gives exactly the design tokens' colours, so the app looks as
before in it. Unit tests `AppThemeTests`, `ProfileStateTests`, `ProfileThemesTests` and
`AvatarImageTests`, UI tests `ProfileThemesFlowUITests` (which also check the drawn colours on
screen), screenshots `ios-profile-*`, `ios-themes-*` and `ios-server-theme-*`. As on Android, the
status bar, the keyboard and the system's own sheets follow the brightness of the drawn colours
in all three modes; the phone's own setting is read from the window, which the app's setting does
not reach, so System follows the phone live (`ProfileThemesFlowUITests` switches the simulator
between light and dark). Differences from Android: a colour value from the engine that is not `#rrggbb` keeps the app's own
colour instead of stopping the app; the screenshots also show the long-press sheet and the delete
question, and the paste sheet with its keyboard. The camera for the profile picture is the
system's camera, as for the chat, and is a device check.

Watching screen shares and cameras (the watching half of 7.5, mirroring Android commit
`6b3821d`): built and checked in the simulator against the fake engine, whose pictures are made in
the app and drawn through the real Metal path. Live tile under the sharer, "Tap to watch" on mobile
data, full screen with volume, landscape button and stop, mini window, unreachable states with
"Try again", the direct connection question. Unit tests `StreamsStateTests` and
`StreamsControllerTests`, UI tests `StreamsFlowUITests`, screenshots `ios-streams-*`. Differences
from Android: the system picture-in-picture window (FR-5.76) came later, see the open points.

Sharing the phone camera (the sharing half of 7.5, mirroring Android commit `c88cfd5`): built and
checked in the simulator against the fake engine and a drawn camera. The voice view's camera
button explains the camera before iOS asks (or points to the system settings after a refusal),
the sheet "Share your camera" shows the picture with the front camera and the switch to the back
camera, nothing is sent before "Start sharing", the "Camera on · n watching" bar with the switch
and Stop sits above the voice bar and the voice view's buttons, a refused start and a camera that
stops by itself say why. The camera is released while the app is in the background or another
sheet takes the preview's place, and back on return; sharing and voice go on. Cancel and Stop
close the camera at once, also while "Start sharing" still waits for the engine, and the camera
closes whenever the app's state says off. Capture with AVFoundation (`ios/Platform/Camera`),
frames handed to the bridge's C function in place, interruptions followed. Unit tests
`CameraShareControllerTests`, `CameraFramesTests` and `CameraSessionWatchTests`, UI tests
`CameraShareFlowUITests`, screenshots `ios-camera-*`. Differences from Android: the camera is
asked for 1280 x 720 (the smallest 16:9 size every iPhone camera offers; the bridge scales it
down to 640 x 360) instead of 640 x 360; "on screen" is every state but the background, as for
watching streams, so the camera still runs while Control Centre or the app switcher covers the
app; there is no picture-in-picture window to pause for; the end-to-end test pattern camera of
Android (`TestSettings.cameraSource`) waits for the iOS end-to-end tests (task 10.4).

Public server browser (2.10, FR-5.9, mirroring Android commit `525a028`): built and checked in
the simulator against the fake engine and a made-up list (`PublicServersMockup`); neither the real
list service nor a listed server is contacted by any test. "Find more" with "Browse public
servers" below Favourites and as a button on the empty list; the "Public servers" screen with
search by name, address or country, country chips, "N of M servers" with Refresh, the rows with
name, "address · country" and the ping line or "No answer", the states loading, failed with "Try
again", refresh failed (the last list kept), empty and no match; "Add" saves the server with the
default identity's name and the row then offers "Connect", which closes the browser and runs the
normal connect flow. Only the rows on screen are pinged, at most four at a time, once per load
and again after Refresh, and not while the browser is closed or the app is in the background.
Unit tests `PublicServersStateTests`, `PublicPingSchedulerTests` and
`PublicServersControllerTests`, UI tests `PublicServersFlowUITests`, screenshots
`ios-public-servers-*`. The screen has no mockup: it follows the Android screen and waits for the
product manager's review of the screenshots. Differences from Android: which rows are on screen
comes from their frames in the list (SwiftUI has no list of the visible rows); the pings pause
when the app goes to the background, not already when Control Centre or the app switcher covers
it, as for streams and the camera; a ping on its way when the browser closes or the app leaves
cannot be called back in the engine, so its answer is dropped and the server is asked again
later; what Android's screen readers hear through polite live regions (loading, the failures, an
empty list) VoiceOver hears as announcements; with the accessibility text sizes the rows wrap their
texts and put "Add" or "Connect" below them, as every list row does since the accessibility pass
(step 10). The end-to-end scenario with a locally served list (AC-5.38 against
the local test server) waits for the iOS end-to-end tests (task 10.4).

Settings from the server list (mockup `01-server-list`, specification section 5 "Mockups and
missing functions"): the settings icon on the server list's title bar, with the VoiceOver label
"Settings" and a 44 pt target, opens the More screen without a connection: a back button "Back to
the server list" and only Identities, Themes and Settings, which are the same screens as on the
More tab. Left out there because they need a server: the profile card and Edit profile (picture
and comment live on the server), Activity (the log of a connection), Blocked people (the list of
the identity used on the connection, cleared when it ends) and Disconnect. Settings leave out the
microphone level (it only moves while the voice runs) and "Default audio output" (which outputs
the phone has is only known during a voice session); every other setting is saved without a
connection. The mockup's search icon is left out: searching the list does not exist. A setting
that fails to save without a connection is only logged: the refusal banner belongs to the
connected screens and would otherwise show up on the next connection. Unit tests in
`MoreStateTests` and `MoreControllerTests`, UI tests `ServerListMoreFlowUITests`, screenshots
`ios-server-list-more-*` and `ios-server-list-settings-*`.

**Note for the maintainer: intended difference from Android.** Android has no settings icon on
the server list yet (`android/app/src/main/kotlin/app/mumcord/mobile/ui/servers/ServerListScreen.kt`),
so there Settings, Themes and Identities are only reachable through the More tab while connected.
iOS brings the icon back as the mockup shows it; Android should follow the same way.

Languages (task 8.1 for iOS and the language of task 8.3, FR-5.82): `scripts/translations.py` also
writes `ios/Mumcord/Resources/<language>.lproj/Localizable.strings` for the 36 languages besides
English and a `Localizable.stringsdict` with the plurals for all 37, from the same sources as
Android. The iOS English file stays the source of the iOS texts; an iOS text takes the translation
of the Android text of the same name where both say the same in English, otherwise a desktop text's
translation with the same English, otherwise it stays English. The plurals use each language's CLDR
forms (Polish, Czech, Irish, Ukrainian and the others with more than two forms are right now;
Japanese, Korean, Chinese and Klingon have one); the number that picks the form is passed apart from
the text's arguments, as on Android. The app follows the system's language for the app and saves it
as the shared `language` setting at every start. Settings has a "Language" section with "Display
language", which shows the language under its own name or "Follow system". CI checks that the
written files are current (`ci-ios.yml`, job "Test groups"). Unit tests `StringsPluralTests`
(English, German, Polish, Czech, Ukrainian, Japanese, Chinese, Klingon), `AppLanguagesTests`,
`MoreControllerTests`; UI tests `LanguageFlowUITests`, screenshots `ios-lang-de-*`.

**Note for the maintainer: intended differences from Android.**

- The language is chosen in the system settings (Settings → Mumcord → Language), which iOS
  offers for every app with more than one language. iOS has no way for an app to switch its own
  language, so "Display language" opens the app's page in the system settings instead of a sheet
  of languages; iOS starts the app afresh in the new language, and the app saves it as the shared
  setting then. The row is always shown (Android hides it on Android 12, which has no language
  per app; every supported iOS version has one).
- The comment counter's VoiceOver text ("1200 of 5000 characters") passes its numbers as text,
  so that they keep no thousands separator while the plural follows the language.

Texts that stay English on iOS (in every language unless named):

- iOS only, with no desktop text of the same English: `form_address_placeholder`.
- `servers_more_back` ("Back to the server list"), shared with Android, has no desktop text of
  the same English: English in every language but German.
- Worded differently than on Android, because iOS says something else: `local_network_text`,
  `local_network_denied`, `local_network_suspected` (iOS's "Local Network" instead of Android's
  "Nearby devices"), `notifications_text` (iOS explains message notifications, Android the voice
  notification), `identities_fingerprint` (two spaces after "SHA-1").
- Mobile-only texts without a translation in `i18n/mobile/<language>.json`: 385 in every
  language but German, which so far only lacks the 18 texts of camera sharing (`camera_reason_share`,
  `camera_share_*`, `camera_on_watching`, `camera_stop_sharing`, `camera_stopped`,
  `camera_problem_*`), as on Android.

Translations for these belong in the desktop repository's files (mobile-only texts) or in
`i18n/mobile/<language>.json`; they are never written by hand into the `.lproj` files.

iPad layout (task 9.2, AC-5.31, mirroring Android commit `204caa1`): built and checked on an iPad
simulator against the fake engine. From a window of 600 x 480 points (Android's 600 x 480 dp) the
connected screens use two columns: the navigation rail with Channels, Messages (with its count) and
More; the channel tree with the banners, the whisper bar, the "Camera on" bar and the voice bar on
the left (340 points); on the right the channel chat, the Messages screens or the More pages, which
also hold Settings, Themes, Edit profile and the activity log. The phone's Chat tab is part of
Channels there and is kept, so a window that becomes narrow again shows the chat as before; the
channel chat counts as read while it is beside the channels. A watched stream fills the right column
of Channels as in mockup `22-tablet-stream`: the sharer and their channel, the stage with LIVE,
viewers, volume, the mini window and full screen buttons and "Stop watching", and a strip with the
two newest messages of the channel chat ("Lobby chat", with "Show the whole chat") above its input
bar; its tile leaves the tree meanwhile. The full screen button opens the whole screen, whose arrow,
VoiceOver's escape gesture and "Leave full screen" (in place of the phone's rotate button) return to
the column; on Messages and More the stream floats as the mini window, whose expand button goes back
to Channels. The full voice view covers both columns, as on Android. Sheets are at most 480 points
wide in the middle of a window that is wide enough for two columns; the limit follows the app-wide
layout, so on a wide iPad it also holds for the sheets over the server list and the other screens
without a connection, as on Android; the system's own presentations (photo picker,
camera, file picker, the share sheet of a backup or a theme) keep the system's iPad look. A window
narrower than 600 points (Split View, Slide Over, Stage Manager) or lower than 480 gets the phone
layout; no iPhone reaches two columns, also not in landscape. Rotating and resizing keep the tab, the
draft, the open stream and every sheet, because they live in the model. A stream needs no landscape
of its own on an iPad: the iPad turns by itself and the whole screen turns with it (iOS ignores an
app's wish for an orientation while it allows multitasking). A hold button (talk, whisper, shout)
that leaves the screen while it is held, because the layout switches, the voice view takes the
bar's place or a stream covers it, lets go, so the voice is not sent on unseen. A stream that plays
by itself in its tile keeps playing, with its last picture, while the tile of the new layout takes
over from the one of the old layout: the controller counts the tiles of each stream and lets the
last one go one turn later. The app has one window (`UIApplicationSupportsMultipleScenes` is off in
`ios/project.yml`): it runs one engine per process, and the layout, the voice and the streams belong
to it, so a second window would share and overwrite them. Split View, Slide Over, Stage Manager and
turning still work. Unit tests `ConnectedLayoutTests` and
`StreamsControllerTests`; UI tests `TabletFlowUITests`; screenshots `ios-tablet-*`; all in the test
group `tablet` on an iPad simulator. The screens without a connection (server list, public servers,
More from the server list, identities, the server form) stay one column across the whole width, as
on Android.

**Note for the maintainer: intended differences from Android.**

- The rule is measured in points on the app's whole window (safe areas included, the keyboard not),
  not with size classes: an iPhone Pro Max in landscape has a regular width size class, and the phone
  layout must not change there.
- Sheets keep to 480 points only in two columns. Android limits every sheet to 480 dp, which also
  narrows the sheets of a phone in landscape; the iPhone's sheets stay as they were.
- Return on a hardware keyboard does not send a message: SwiftUI's multi-line text field takes the
  key before the app sees it (tried with `onKeyPress`), so sending from a keyboard cover needs a UIKit
  text view; left for later. The send button and the on-screen keyboard work as on the phone.
- No end-to-end scenario yet (Android's `TabletFlowTest`): the iOS end-to-end tests are open (task
  10.4). The UI tests cannot resize the window on the simulator; the debug option
  `-mumcordSplitWidth` narrows the window while the iPad stands upright, so turning it stands in for
  dragging the Split View divider. Real Split View, Slide Over and Stage Manager windows are a device
  check.
- The right column has no accessibility container of its own (Android's `main-column` test tag):
  in SwiftUI it would take the place of the chat's and the stream column's own containers.
- One more screenshot than Android: a sheet in two columns (`ios-tablet-person-sheet-*`).
- As on Android, the mockups' elements without a function stay out: the chat header's search and
  info icons, the stream header's settings icon and its resolution and frame rate, the "+" of the
  input bar (the image and GIF buttons take its place).

**Open points from the review of the iPad layout (for the maintainer).**

- The channel chat counts as read while a stream covers it. In two columns a stream in the right
  column of Channels leaves only the strip with the two newest messages, and the whole screen leaves
  none; the app still treats the chat as on screen (`showsChannelChat`), marks new messages read and
  holds back their notifications as "chat open". Android does the same (`showsChannelChat` in
  `ConnectedState.kt`, used for the chat's `shown` in `AppViewModel.kt`), also for a phone's full
  screen stream over the Chat tab, so iOS keeps it for now. A fix (the stream's view taken into
  account, and the chat told again when a stream opens or closes) would be a change for both apps.
- In two columns the channel chat's unread count has no place to show while Messages or More is
  open: the rail has no Chat item. The same on Android; a badge on the rail's Channels item would be
  a change for both apps.
- On Messages or More the opened stream floats as the mini window; if the window then becomes
  narrow, the stream's view is still "full", which the phone layout shows full screen. The same on
  Android.
- At exactly 600 points the right column, the chat, is only 172 points wide (600 minus the rail and
  the 340-point left column). The same threshold as on Android.
- Switching between one column and two builds the connected screens again: the chat's scroll
  position goes back to the newest message, the keyboard loses its focus and a notice banner in the
  chat starts its four seconds again. The notice is no longer read out a second time by VoiceOver;
  it is announced when it changes, not when its banner appears. Keeping the rest needs the scroll
  position and the focus in the model.
- Android keeps a plain set of the tiles on screen (`StreamsController.tileShown`); whether a
  layout switch there hands a playing stream over between two tiles the same way was not checked.

Accessibility pass (task 9.4, AC-5.33, mirroring Android commits `8d4fc2a` and `a81d199`): built
and checked in the simulator against the fake engine. VoiceOver says politely who starts talking in
the user's channel with Android's rules and texts ("Anna is talking", "Anna and Ben are talking",
"Anna and 2 other people are talking"): at most one announcement every five seconds, people who
start within that time named together, the same person again only after 30 seconds, never the user
and never the end of talking; it runs only while VoiceOver is on and the voice is connected, reads
the people from the session state on the main thread, never from the audio path, and queues the
sentence behind what VoiceOver is saying. Mute and deafen in the voice bar and the voice view say
"Muted" and "Deafened" as their value; the volume sliders say the percentage shown instead of their
share of the track. Every screen reads its title first, as a heading (also before the back button and
the voice view's chevron); sheets are modal for VoiceOver and move its focus to their title; on the
iPad the rail, the left column with the voice bar and the right column are read one after the other.
A modifier on the app's root that was meant to hide the screen behind a sheet (`accessibilityHidden`
with the value false while no sheet was open) undid the hiding of the views below it, so VoiceOver
read the backdrop, the dots, the server tile's initials and other decoration; it is gone, and the
sheets' own modal trait keeps VoiceOver inside them. The small figure below the settings
(`SettingsFigure`) is among the views that are hidden again. Text follows the system's text size up
to 235 % (`largestTextSize`, the first step past 200 %); the two larger steps keep that size. With the
accessibility sizes list rows wrap their texts and move their end (a button, a value, a switch, a
chevron) below them, as on Android: this settles the rows that ended in "…" (server list, public
servers, Messages, More, Settings, the sheets' rows). The voice bar's two lines, the voice view's
status line and the hint lines ("Jonas shared a file …") wrap; tab labels shrink to fit down to the
normal size; the labels under the voice view's round buttons shrink until their longest word fits, so
no word breaks in the middle. Lines that stay single and end in "…" at every size, as on Android: the
quote in a reply and the channel or person names that do not fit their row. With Reduce Motion the
chat's input bar jumps above the keyboard instead of gliding; the app adds no other animation of its
own (sheets, the voice bar and the mini window come and go without one). The audit finds no target
under 44 pt on the checked screens; the 8 pt microphone level of the voice view now shares one
element with its hint. Debug builds started with `-mumcordAccessibilityProbe YES` list what
VoiceOver reaches, with headings and modal elements, for the UI tests (XCUITest lists every
view and no traits). Unit tests `TalkingAnnouncerTests` and `AccessibilityLabelTests`, UI tests
`AccessibilityUITests` (with Xcode's accessibility audit) and, on an iPad, `TabletAccessibilityUITests`,
screenshots `ios-large-text-*` (server list, server form, channels with the voice bar, voice view,
chat, Messages, Settings).

**Note for the maintainer: intended differences from Android.**

- The largest text size is 235 %, not 200 %: iOS's sizes come in steps (194 % and 235 % around 200 %),
  and the app stops at the first one past 200 %. Android follows any font scale.
- The voice bar's lines, the voice view's status line and the hint lines wrap at the accessibility
  sizes; on Android they end in "…". The labels under the voice view's buttons shrink so that no word
  breaks; Android has room for them at 200 %.
- Announcements are VoiceOver announcements queued behind its speech; Android uses a polite live
  region. The talking announcement does not need Android's emptying after the gap.
- When a sheet closes, VoiceOver's focus is not moved back to the control that opened it (Android
  does this); SwiftUI has no way to name the opener without a focus state on every control that
  opens a sheet. VoiceOver picks the element itself.
- The audit of the UI tests leaves out contrast, Dynamic Type, clipped text and element detection,
  which report the app's own font scaling, the film grain and decorative initials as faults (see
  `AccessibilityUITests`); Android's checks run on every screenshot.
- The rows of a settings switch read the title twice (the row's text, then the switch with the same
  label), as before; Android merges them.

Crash reports (the crash-report part of step 8 of [ios-plan.md](ios-plan.md), FR-5.103, decision
D-9, mirroring Android commits `25e177f` and `9d24de5`): built and checked in the simulator. Crash
reporting starts first thing in `MumcordApp.init` (`ios/Platform/Crash/CrashReporting.swift`):
`crashInstall` with its own folder `Application Support/crash-reports`, the app version and the
app's two folders (its data container and its install folder, both named by a random id of the
install) as private roots, shown as `<private>`. The engine itself records Rust panics and the
fatal signals SIGSEGV, SIGBUS, SIGILL, SIGFPE and SIGABRT. The app adds its own code, as Android's
`ForeignCrashHandler` does for Kotlin: an uncaught Objective-C exception is saved at once through
`crashRecordForeign` (its type and frames; the engine drops the message), after which SIGABRT goes
back to the system so the following `abort()` is not saved a second time as a native crash; a Swift
runtime failure (failed precondition, `fatalError`, nil unwrapped, index out of range, overflow)
ends the app with SIGTRAP, which a small C handler (`CrashTrap.c`, async-signal-safe: open, write,
close only) notes as the frames of the crashed thread, each as image name and offset, and the next
start turns into a report of kind "foreign" through `crashRecordForeign`. The screens are those of
Android: the notice "Mumcord closed unexpectedly." on the server list with "Report…" and "Dismiss";
the sheet "Send crash report?" with exactly the text that is sent (`crashUploadPreview` for the
comment typed), the comment, where it goes and what it shares, sending only on "Send report" and
only while the text shown is the one of the comment; the list of saved reports with "Report
crash…", "Delete" and "Delete all", each delete after a question. Unexpected exits (the system
ending the app) bring no notice and are not listed. The app reaches the reports only through
`CrashSource`; the tests use `FakeCrashSource`, which records what would be sent. Unit tests
`CrashControllerTests` and `CrashReportingTests` (the C handler's record on a made-up stack, the
next start, the exception handler), UI tests `CrashFlowUITests` (the notice, the sheet, the list,
and two runs that really end the app with the debug action `-mumcordCrash swift|exception` and
check the report of the next start: kind "foreign", no name, no address, no folder), screenshots
`ios-crash-*`.

**Note for the maintainer: intended differences from Android.**

- (No longer a difference: the list is under More → About → Crash reports, as on Android, since
  the About screen exists; see below.)
- "Shared: … your phone's system details (such as the iOS version and processor)" names iOS and
  leaves out memory, which the engine does not collect on iOS; the text therefore stays English
  in every language until it is translated (`crash_upload_shared`).
- A Swift runtime failure is saved at the next start, not while the app ends (a signal handler
  must not allocate). Its report therefore carries the time, the log lines and the run time of
  that next start; its frames are offsets into the images (`Mumcord + 76476`), symbolised with
  the build's dSYM. Its cause is "Swift runtime failure (SIGTRAP)": the message of the failure is
  never read.
- The debug action `-mumcordCrash swift|exception` (debug builds only) ends the app on purpose;
  Android has none.

About Mumcord and the update notice (the rest of step 8, FR-5.100, FR-5.102, AC-5.39, decision
D-9, mirroring Android commit `423bf93`): built and checked in the simulator. More → About Mumcord
(with the app version on its row) names the app version and the engine version of the bridge
(`engineVersion()`), opens the source code of exactly this version (`/tree/vX.Y.Z` for a release
build, the repository otherwise), the third-party licences and the crash reports, and says what
the app contacts besides the servers. The licences are `THIRD_PARTY_NOTICES.txt` in the app: a
build phase in `project.yml` copies the file named by `MUMCORD_NOTICES_FILE`, else the
hand-written `THIRD_PARTY_NOTICES` of the repository with a note, as Android's development
builds do. The update check (`ios/Mumcord/Update`) is Android's: when the app comes to the front,
at most once a day, only with Settings → Updates → "Check for updates" on (the engine setting
`update_check`, default on) and never in a debug build or a build whose version is no `X.Y.Z`;
it asks `api.github.com/repos/Mumcord/mumcord-mobile/releases/latest` with nothing but the request
itself (no cookies, no cache, no redirects followed, the answer cut off at 256 KiB, read as strict
JSON; only a published final `vX.Y.Z` release with the expected page counts); a failure counts as
the day's check and is logged by its kind only. What it found, when it last asked and the closed
version live in `UserDefaults`. The notice "Version X is available." stands on the server list
(below the crash notice) and at the top of About. Unit tests `UpdateRulesTests`,
`LatestReleaseTests`, `UpdateCheckerTests`, `AboutControllerTests`; UI tests `AboutFlowUITests`
(against `FakeReleaseSource`; GitHub is never asked); screenshots `ios-about-*`.

**Note for the maintainer: intended differences from Android (About and update notice).**

- The notice only says "Version X is available." (FR-5.102): iOS cannot install what a release
  carries. Its action is "Open TestFlight" (iOS only, English in every language until it is
  translated) instead of "Download", and it has no second line about the browser.
- The TestFlight page comes from the build setting `MUMCORD_TESTFLIGHT_URL` (`project.yml`, empty
  by default; only an `https` address counts), carried into the app as the Info.plist key
  `MumcordTestFlightURL`. While it is empty the notice has only "Not now". The release build
  must set it once TestFlight is set up (10.3); a debug launch takes `-mumcordTestFlight <url>`.
- The update check compares with the tags of the mobile repository, which Android and iOS share:
  a release tagged before its iOS build is in TestFlight is announced on iOS too.
- There is no iOS release workflow yet that generates the complete notices (Rust crates and the
  app's libraries); until 10.3 every iOS build carries the hand-written part with the note.

## Open tasks

### Edit and delete own messages (FR-5.121, AC-5.45) – done

Built on iOS after the Android commits `feat(design): message row parts for edited and deleted
messages`, `feat(android): edit and delete own chat messages` and `feat(android): a deleted
message leaves the notification that shows it`: the actions of a message (holding its text, or
the "more" button at its end), editing in the message field with Save and Cancel and what was
typed put aside, the question before deleting, the 24 hours for "Edit"
(`-mumcordEditWindowMs` shortens them in debug builds), changes that were not sent ("Try
again", "Discard edit", "Dismiss"), changes of other people in place, the reply header of an
edited or deleted original, "Message deleted" in the Messages list and in the strip under a
stream, and the notification centre taking a deleted message out. Tests: `ChatStateTests`,
`ChatControllerTests`, `MessageNotificationCenterTests`, `MessagesStateTests`,
`ChatFlowUITests`; screenshots `ios-chat-changes`, `ios-chat-message-actions`,
`ios-chat-editing`, `ios-chat-delete`.

Differences from Android: the "more" button is a stop of its own for VoiceOver next to the
message (TalkBack reaches it the same way); the iOS UI test of a change by somebody else uses the
debug option `chat-changes-live`, because a UI test cannot reach the fake engine. Still open, as
for every iOS feature: the end-to-end half against the local test server (plan step 11).

### 10.3 Release: TestFlight and About screen (FR-5.102)

Signed build on a macOS runner, TestFlight upload (the About screen with engine version and
licences exists; the release build sets `MUMCORD_TESTFLIGHT_URL` for the update notice and
`MUMCORD_NOTICES_FILE` for the complete notices). Needs the Apple Developer account's signing certificate, provisioning profile and an
App Store Connect API key as GitHub secrets in a protected environment (like
`android-release`), created by the product manager. CI so far only builds and tests the
simulator app; linking for a real device is first proven here.

### "Always on" talk mode (FR-5.120, AC-5.44, decision D-12) – done

Built on iOS after the Android commits `feat(android): offer the "Always on" talk mode in the
voice view and the settings` and `test(android): screenshots of "Always on" in the voice view and
the settings`, with the same bridge call (`setTalkMode(.continuous)`): "Always on" is the third
choice of the talk mode switch in the voice view and of Settings → Talk mode, and applies at once
like the other modes. The voice view has no "Hold to talk" button in this mode; it shows the
microphone level with the hint "Everything your microphone picks up is sent until you mute
yourself.", and the area grows with the hint at large text sizes. The first start keeps its two
choices, the recommended default of the specification's open question (section 13). The fake
engine reports the user as talking in this mode until they mute or deafen themselves; the debug
option `always-on` starts with the mode saved. Tests: `AppModelVoiceTests`,
`MoreControllerTests`, `VoiceFlowUITests`, `SettingsFlowUITests`, `AppFlowUITests`; screenshots
`ios-voice-view-always-on`, `ios-large-text-voice-view-always-on`,
`ios-settings-talk-mode-sheet`, and the voice view screenshots again with three segments.

Background and lock screen need no change: the microphone keeps running as with voice activity
(FR-5.30). Still open: the real-iPhone check that the desktop keeps hearing it while the phone is
locked ([device checklist](device-checklist.md), section 2), and, as for every iOS feature, the
end-to-end half against the local test server (plan step 11).

## Open points from the iOS work so far

- Contrast of the built-in themes (the desktop's derived colours in
  `bridge/src/themes/vectors.json`):
  the text on the danger colour (`onAccent` on `danger`, black there: the label of a danger button
  such as "Kick" or "Ban") reaches only 3.26:1 in Deep Ocean light and 3.45:1 in Forest light,
  below 4.5:1. Android did not change these colours either;
  the colours come from the engine's theme derivation, so the fix belongs there, for both apps and
  the desktop. Every other text and control pair of the four built-in themes passes.
- Animated GIFs and pictures in the chat keep playing with Reduce Motion, as on Android. iOS 18 has a
  separate setting for animated images ("Auto-Play Animated Images"); following it needs a newer
  deployment target or a check at run time.
- The VoiceOver pass on a real iPhone and iPad (device checklist, section 10): hearing the
  announcements, the focus moving into a sheet, the rotor's actions, Reduce Motion and the largest
  text size cannot be checked by the simulator's tests.

- The small decorative figure below the settings (`SettingsFigure`) is meant to show only while
  the list is pulled past its end. On the server list's Settings, which has no voice bar and no
  tabs below it, the Language section makes the list long enough to scroll, and at rest at its
  end the figure now stands in the space above the home indicator. The product manager looked
  at it on 2026-11-25: it stays as it is.
- Screenshots are large (about 37 MB for the Messages set alone); shrink the PNGs. The sets
  of moderation, More, the activity log and the settings show how: saved with a palette of 256
  colours and no dithering (Pillow, `quantize(colors=256, method=MAXCOVERAGE, dither=NONE)`),
  a picture takes about 0.1 to 0.2 MB instead of 0.9 to 1.7 MB, and no colour is off by more
  than 7 of 255. The older sets are still as they were.
- Wording needing product review: the notification explanation sheet ("Mumcord shows private
  messages and mentions as notifications while you are connected.") and the camera permission
  text ("Mumcord uses the camera to read the codes shown by the desktop app and to take photos
  you choose to send in a chat."). That text is the one iOS shows in its own camera question, and
  it does not mention sharing the camera with the channel, which the app now also does; it was
  left as it is, because neither the specification nor Android gives a text for it.
- Product review: editing a formatted comment on the phone flattens it. The editor shows the
  comment as plain text and saves plain text (FR-5.80 says nothing about formatting), so a comment
  set on the desktop with bold text, links or a picture loses them, without a word, when the user
  fixes a typo on the phone. Android does the same (`ProfileController.open` starts from the
  comment's plain text). Decide whether the phone should warn before saving over such a comment,
  keep it read-only, or accept the loss; then change both apps together.
- The comment counter counts the typed characters, as on Android, while the engine checks the
  comment as Mumble HTML (a `<` or `&` takes four or five characters, a line break `<br>`, and
  the engine may add its status lines). A comment the counter lets through can therefore be
  refused; iOS then says "Can't save: your comment is too long for this server" instead of the
  general error. Counting what will be sent needs the bridge to say it, for both apps.
- Headset behaviour differs from Android on purpose: on iOS the system's End button always
  leaves the session, only the CallKit mute action toggles mute. Wired EarPods' single press
  therefore leaves. Decide after trying real headsets (one function, `endRequestMeans`).
- A test with real QR transfer parts (host tool `e2e/transfer-maker`) is not run on iOS.
- There are no iOS end-to-end tests against the local test server yet (task 10.4): the
  simulator half of `e2e/run.sh` (the same scenarios against the test server on `localhost`, run
  in the iOS CI job) and the iOS column of [acceptance.md](acceptance.md) are open.

- Camera sharing, still open on iOS: the real camera on a real iPhone (the picture, upright for
  both cameras, as the phone turns and right after a switch, unmirrored on the desktop, the
  camera indicator going off after Stop and in the background, a phone call, another app or
  Split View taking the camera and the picture coming back); an
  end-to-end scenario with `e2e/stream-peer --viewer` against the local test server. As on
  Android, the app tells the engine when it releases the camera or the system interrupts it
  (`setCameraPaused`), so desktop viewers see "paused" instead of the last picture (FR-5.75);
  that the desktop shows it is only seen with a real iPhone.
- Streams: the system's picture-in-picture window (FR-5.76) is built with
  `AVPictureInPictureController` and an `AVSampleBufferDisplayLayer` over the opened stream's
  picture (`ios/Platform/Video/PictureInPicture.swift`): the stream view copies each picture into
  a pooled NV12 buffer for it, goes on taking pictures in the background while the window is
  shown (without Metal, which iOS forbids there) and the opened stream stays watched; closing the
  window stops watching. Unit tests `PictureInPictureTests`, `StreamsStateTests`,
  `StreamsControllerTests`. Differences from Android: the window shows only the picture, without
  the status text of a stream that pauses or cannot be reached (the last picture stays). Only a
  real iPhone shows that the window opens by itself when leaving the app with the voice session's
  audio category, plays on in the background and that its buttons work (device checklist,
  section 9). Still open on iOS: real
  streams from the desktop app on a real iPhone (picture, sound, decoding load, rotation); an
  end-to-end scenario with `e2e/stream-peer` against the local test server. The status bar stays
  dark on the black full screen in the light theme.

## CI notes

- Runner noise seen repeatedly: a macOS runner without the "iPhone 17" simulator ("Unable to
  find a device matching …"), and `NativeAudioTests` aborting with "RPC timeout … deadlocked".
  Both pass on re-run. `scripts/build-ios.sh` now picks the newest available iPhone simulator, or
  creates one, when "iPhone 17" is missing (plan step 0); not yet proven on a runner that lacks
  it. The audio test abort is still open.
- The test group `output-settings` failed in CI because a tap on the voice bar came while the bar
  was still moving in and did not open the voice view. Every test now opens the voice view through
  one helper that waits until the bar holds still and taps once more if needed (plan step 0);
  proof on GitHub's runners is still to come.
- The first UI test of a group on a cold simulator used to time out; every test group now
  starts the app once before its tests.
- On a Mac whose simulator has a camera (seen with Xcode 26.6 and the iOS 26.5 simulator),
  `ChatFlowUITests.testAddingAnImageOffersThePhotoLibraryAndTheCamera` fails: it expects the
  simulator to have no camera, and there the camera screen opens. It fails the same way on the
  commit before the More tab and moderation were built.
- Seen once in a full local run and green on the next run:
  `IdentitiesScreenshotUITests.testImportWrongPasswordDark`.
- `ProfileThemesFlowUITests.testSystemFollowsALightAndADarkPhoneAndComesBackToItAfterDark` switches
  the simulator between light and dark. A simulator that has been running for a long time can
  ignore that switch, and the test then fails with a light screen where it expects a dark one;
  after shutting the simulator down and booting it again the test passes (three of three runs).
- `DesignReferenceUITests.testComponentGalleryShowsEveryGroup` ("the gallery does not scroll to
  its last group") failed whenever its drag started on the slider, which happened every time once
  the profile picture's avatar size made the gallery taller. It now tries another starting point
  where a drag moved nothing.
- Every pushed commit gets its own complete CI run. When the macOS queue is long, cancel the
  queued iOS runs of superseded commits that do not change `ios/**`.
- SwiftUI section headers are drawn in capitals; UI tests must look for "MOBILE DATA", not
  "Mobile data".

## Real-device checks

All iOS behaviour that only a real iPhone can show is listed in the
[device checklist](device-checklist.md).
