// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine to the voice states of the Android screenshot tests
/// and keeps a picture of each in both themes, as `ios-<name>-<theme>`. CI publishes them next
/// to the Android ones, so the two platforms can be compared. Each state has its own test
/// method, so a failure names the screen.
final class VoiceScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        // The sheets slide in and the lists settle; the picture is taken once they are still.
        Thread.sleep(forTimeInterval: 0.5)
        keepScreenshot(of: app, named: "ios-\(name)-\(theme)")
    }

    /// The server list with Nordlicht at the top, with its ping answers.
    private func launchWithServers(_ options: String, theme: String) -> XCUIApplication {
        let app = launchApp("servers," + options, theme: theme, locale: "en_US")
        expectAppears(app.element(containing: "5 online · 24 ms"))
        expectAppears(app.element(containing: "Offline"))
        return app
    }

    private func launchConnected(_ options: String, theme: String) -> XCUIApplication {
        let app = launchWithServers(options, theme: theme)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.row("channel-row", containing: "Lobby"))
        expectAppears(app.row("person-row", containing: "Jonas"))
        return app
    }

    // MARK: States

    private func voiceBar(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        expectAppears(app.element("voice-bar"))
        capture(app, "channels-voice-bar", theme: theme)
    }

    private func pushToTalk(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        openVoiceViewThroughTheBar(in: app)
        expectAppears(app.element("voice-hold"))
        capture(app, "voice-view-ptt", theme: theme)
    }

    private func voiceActivity(theme: String) {
        let app = launchConnected("voice-server,level", theme: theme)
        openVoiceViewThroughTheBar(in: app)
        expectAppears(app.element("voice-level"))
        capture(app, "voice-view-activity", theme: theme)
    }

    /// "Always on": no hold button, the level meter with its own hint, the user talking.
    private func alwaysOn(theme: String) {
        let app = launchConnected("voice-server,always-on,level", theme: theme)
        openVoiceViewThroughTheBar(in: app)
        expectAppears(app.element("voice-level"))
        expectAppears(app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'voice-tile' AND label CONTAINS 'Lea (you)' AND value BEGINSWITH 'Talking'"
        )).firstMatch)
        capture(app, "voice-view-always-on", theme: theme)
    }

    private func muted(theme: String) {
        let app = launchConnected("voice-server,ptt,self-muted", theme: theme)
        openVoiceViewThroughTheBar(in: app)
        expectAppears(app.row("voice-mute", containing: "Unmute microphone"))
        capture(app, "voice-view-muted", theme: theme)
    }

    private func whisperBar(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        tapWhenReady(app.row("person-row", containing: "Jonas"))
        tapWhenReady(app.element("person-whisper"))
        expectAppears(app.element("whisper-bar"))
        capture(app, "whisper-bar", theme: theme)
    }

    private func personSheet(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        tapWhenReady(app.row("person-row", containing: "Jonas"))
        expectAppears(app.element("person-whisper"))
        capture(app, "person-sheet-whisper", theme: theme)
    }

    private func microphoneExplain(theme: String) {
        // The sheet opens with the connection and hides the channels from the test.
        let app = launchWithServers("mic-ask", theme: theme)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.element("microphone-continue"))
        capture(app, "mic-explain", theme: theme)
    }

    private func microphoneDenied(theme: String) {
        let app = launchConnected("mic-declined", theme: theme)
        expectAppears(app.element("microphone-banner"))
        capture(app, "mic-denied", theme: theme)
    }

    private func localNetworkExplain(theme: String) {
        let app = launchWithServers("localnet", theme: theme)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.element("local-network-continue"))
        capture(app, "localnet-explain", theme: theme)
    }

    private func localNetworkDenied(theme: String) {
        let app = launchWithServers("localnet-refused,unreachable", theme: theme)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.element(containing: "Mumcord may not access your local network"))
        capture(app, "localnet-denied", theme: theme)
    }

    /// Mockup `24-voice-quality-panel` (mobile issue #48): the ping chip of the voice view opens it.
    private func qualityPanel(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        openVoiceViewThroughTheBar(in: app)
        tapWhenReady(app.element("voice-quality-chip"))
        expectAppears(app.element("voice-quality-panel"))
        expectAppears(app.element(containing: "Estimated bandwidth incl. headers"))
        capture(app, "voice-quality-panel", theme: theme)
    }

    /// Mockup `23-channel-audio`: the "Music" preset for the Gaming channel, from its menu.
    private func channelAudio(theme: String) {
        let app = launchConnected("voice-server,ptt", theme: theme)
        app.row("channel-row", containing: "Gaming").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.0)
        tapWhenReady(app.element("channel-menu-audio"))
        expectAppears(app.element("channel-audio"))
        tapWhenReady(app.element("channel-audio-preset-music"))
        expectAppears(app.element(containing: "Follow global setting (96 kbit/s)"))
        capture(app, "channel-audio", theme: theme)
    }

    // MARK: Tests

    func testQualityPanelDark() { qualityPanel(theme: "dark") }
    func testQualityPanelLight() { qualityPanel(theme: "light") }
    func testChannelAudioDark() { channelAudio(theme: "dark") }
    func testChannelAudioLight() { channelAudio(theme: "light") }

    func testVoiceBarDark() { voiceBar(theme: "dark") }
    func testVoiceBarLight() { voiceBar(theme: "light") }
    func testPushToTalkDark() { pushToTalk(theme: "dark") }
    func testPushToTalkLight() { pushToTalk(theme: "light") }
    func testVoiceActivityDark() { voiceActivity(theme: "dark") }
    func testVoiceActivityLight() { voiceActivity(theme: "light") }
    func testAlwaysOnDark() { alwaysOn(theme: "dark") }
    func testAlwaysOnLight() { alwaysOn(theme: "light") }
    func testMutedDark() { muted(theme: "dark") }
    func testMutedLight() { muted(theme: "light") }
    func testWhisperBarDark() { whisperBar(theme: "dark") }
    func testWhisperBarLight() { whisperBar(theme: "light") }
    func testPersonSheetDark() { personSheet(theme: "dark") }
    func testPersonSheetLight() { personSheet(theme: "light") }
    func testMicrophoneExplainDark() { microphoneExplain(theme: "dark") }
    func testMicrophoneExplainLight() { microphoneExplain(theme: "light") }
    func testMicrophoneDeniedDark() { microphoneDenied(theme: "dark") }
    func testMicrophoneDeniedLight() { microphoneDenied(theme: "light") }
    func testLocalNetworkExplainDark() { localNetworkExplain(theme: "dark") }
    func testLocalNetworkExplainLight() { localNetworkExplain(theme: "light") }
    func testLocalNetworkDeniedDark() { localNetworkDenied(theme: "dark") }
    func testLocalNetworkDeniedLight() { localNetworkDenied(theme: "light") }
}
