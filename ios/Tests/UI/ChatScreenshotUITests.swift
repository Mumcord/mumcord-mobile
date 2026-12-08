// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Drives the app against the fake engine to the states of the Android chat screenshot test
/// and keeps a picture of each in both themes, as `ios-<name>-<theme>`. CI publishes them next
/// to the Android ones, so the two platforms can be compared. Each state has its own test
/// method, so a failure names the screen.
final class ChatScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String, theme: String) {
        // The sheets slide in and the pictures are decoded; the picture is taken once they are still.
        Thread.sleep(forTimeInterval: 1)
        keepScreenshot(of: app, named: "ios-\(name)-\(theme)")
    }

    /// Connects to Nordlicht and opens the Chat tab.
    private func openChat(_ options: String, theme: String) -> XCUIApplication {
        let app = launchApp("servers," + options, theme: theme, locale: "en_US")
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.row("channel-row", containing: "Lobby"))
        tapWhenReady(app.element("Chat"))
        expectAppears(app.element("chat-screen"))
        return app
    }

    // MARK: States

    private func chat(theme: String) {
        let app = openChat("chat", theme: theme)
        expectAppears(app.row("chat-message", containing: "Sure, give me five minutes."))
        capture(app, "chat", theme: theme)
    }

    /// "Hide offensive words" on (FR-5.151): words and a name masked as the bridge masks them.
    private func contentFilter(theme: String) {
        let app = openChat("chat,chat-content-filter", theme: theme)
        expectAppears(app.row("chat-message", containing: "What the f***?"))
        capture(app, "chat-content-filter", theme: theme)
    }

    private func reply(theme: String) {
        let app = openChat("chat,chat-reply", theme: theme)
        expectAppears(app.element("Cancel reply"))
        capture(app, "chat-reply", theme: theme)
    }

    private func mentionAutocomplete(theme: String) {
        let app = openChat("chat,chat-mention", theme: theme)
        expectAppears(app.row("chat-mention", containing: "@Jonas"))
        capture(app, "chat-mention-autocomplete", theme: theme)
    }

    private func gifFavourites(theme: String) {
        let app = openChat("chat,chat-gifs", theme: theme)
        expectAppears(app.element("Send GIF 6"))
        capture(app, "gif-favourites", theme: theme)
    }

    private func linkWarning(theme: String) {
        let app = openChat("chat,chat-link-warning", theme: theme)
        expectAppears(app.element("link-warning"))
        capture(app, "chat-link-warning", theme: theme)
    }

    private func imageViewer(theme: String) {
        let app = openChat("chat,chat-viewer", theme: theme)
        expectAppears(app.element("Close image"))
        capture(app, "chat-image-viewer", theme: theme)
    }

    private func empty(theme: String) {
        let app = openChat("plain", theme: theme)
        expectAppears(app.element("chat-empty"))
        capture(app, "chat-empty", theme: theme)
    }

    // Edited and deleted messages (FR-5.121): an edit by somebody else, a deleted message with a
    // reply to it, an own edited message and an own edit that was not sent yet.

    private func changes(theme: String) {
        let app = openChat("chat,chat-changes", theme: theme)
        expectAppears(app.row("chat-message", containing: "Message deleted"))
        capture(app, "chat-changes", theme: theme)
    }

    private func messageActions(theme: String) {
        let app = openChat("chat,chat-changes,chat-message-actions", theme: theme)
        expectAppears(app.element("message-action-edit"))
        capture(app, "chat-message-actions", theme: theme)
    }

    private func editing(theme: String) {
        let app = openChat("chat,chat-changes,chat-editing", theme: theme)
        expectAppears(app.element("chat-edit-bar"))
        capture(app, "chat-editing", theme: theme)
    }

    private func deleteQuestion(theme: String) {
        let app = openChat("chat,chat-changes,chat-delete", theme: theme)
        expectAppears(app.element("message-delete-confirm"))
        capture(app, "chat-delete", theme: theme)
    }

    // Reactions and the emoji picker (FR-5.122, FR-5.123); no mockup, as on Android.

    private func reactionChips(theme: String) {
        let app = openChat("chat,chat-reactions", theme: theme)
        expectAppears(app.element("reaction-more-chips"))
        capture(app, "reactions-chips", theme: theme)
    }

    private func quickRow(theme: String) {
        let app = openChat("chat,chat-reactions,reactions-quick", theme: theme)
        expectAppears(app.element("quick-reaction-more"))
        capture(app, "reactions-quick-row", theme: theme)
    }

    private func picker(theme: String) {
        let app = openChat("chat,chat-reactions,reactions-picker,skin-tone-3,recent-emoji", theme: theme)
        expectAppears(app.element("emoji-picker-item"))
        capture(app, "reactions-picker", theme: theme)
    }

    private func pickerSearch(theme: String) {
        let app = openChat("chat,chat-reactions,reactions-search", theme: theme)
        expectAppears(app.element("emoji-picker-item"))
        capture(app, "reactions-picker-search", theme: theme)
    }

    private func whoReacted(theme: String) {
        let app = openChat("chat,chat-reactions,reactions-who", theme: theme)
        expectAppears(app.element("reactions-sheet"))
        capture(app, "reactions-who", theme: theme)
    }

    func testReactionChipsDark() { reactionChips(theme: "dark") }
    func testReactionChipsLight() { reactionChips(theme: "light") }
    func testQuickRowDark() { quickRow(theme: "dark") }
    func testQuickRowLight() { quickRow(theme: "light") }
    func testPickerDark() { picker(theme: "dark") }
    func testPickerLight() { picker(theme: "light") }
    func testPickerSearchDark() { pickerSearch(theme: "dark") }
    func testPickerSearchLight() { pickerSearch(theme: "light") }
    func testWhoReactedDark() { whoReacted(theme: "dark") }
    func testWhoReactedLight() { whoReacted(theme: "light") }

    // MARK: Tests, one per state and theme

    func testChangesDark() {
        changes(theme: "dark")
    }

    func testChangesLight() {
        changes(theme: "light")
    }

    func testMessageActionsDark() {
        messageActions(theme: "dark")
    }

    func testMessageActionsLight() {
        messageActions(theme: "light")
    }

    func testEditingDark() {
        editing(theme: "dark")
    }

    func testEditingLight() {
        editing(theme: "light")
    }

    func testDeleteQuestionDark() {
        deleteQuestion(theme: "dark")
    }

    func testDeleteQuestionLight() {
        deleteQuestion(theme: "light")
    }

    func testChatDark() {
        chat(theme: "dark")
    }

    func testChatLight() {
        chat(theme: "light")
    }

    func testReplyDark() {
        reply(theme: "dark")
    }

    func testReplyLight() {
        reply(theme: "light")
    }

    func testMentionAutocompleteDark() {
        mentionAutocomplete(theme: "dark")
    }

    func testMentionAutocompleteLight() {
        mentionAutocomplete(theme: "light")
    }

    func testGifFavouritesDark() {
        gifFavourites(theme: "dark")
    }

    func testGifFavouritesLight() {
        gifFavourites(theme: "light")
    }

    func testLinkWarningDark() {
        linkWarning(theme: "dark")
    }

    func testLinkWarningLight() {
        linkWarning(theme: "light")
    }

    func testImageViewerDark() {
        imageViewer(theme: "dark")
    }

    func testImageViewerLight() {
        imageViewer(theme: "light")
    }

    func testEmptyDark() {
        empty(theme: "dark")
    }

    func testEmptyLight() {
        empty(theme: "light")
    }

    // File sharing (FR-5.110 … FR-5.114), the same states as Android's `ChatScreenshotTest`.

    private func files(theme: String) {
        let app = openChat("chat,chat-files", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "file-card").firstMatch)
        capture(app, "files-cards", theme: theme)
    }

    private func fileStates(theme: String) {
        let app = openChat("chat,chat-file-states", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "file-stop-sharing").firstMatch)
        capture(app, "files-states", theme: theme)
    }

    private func fileConfirm(theme: String) {
        let app = openChat("chat,chat-files,chat-file-confirm,metered", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "file-confirm-download").firstMatch)
        capture(app, "files-confirm", theme: theme)
    }

    private func fileRisky(theme: String) {
        let app = openChat("chat,chat-files,chat-file-risky", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "file-confirm-download").firstMatch)
        capture(app, "files-risky", theme: theme)
    }

    private func attachMenu(theme: String) {
        let app = openChat("chat,chat-attach,metered", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "attach-file").firstMatch)
        capture(app, "files-attach", theme: theme)
    }

    private func attachUnavailable(theme: String) {
        let app = openChat("chat,chat-attach,files-unavailable", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "attach-file").firstMatch)
        capture(app, "files-attach-unavailable", theme: theme)
    }

    private func chips(theme: String) {
        let app = openChat("chat,chat-file-chips,metered", theme: theme)
        expectAppears(app.descendants(matching: .any).matching(identifier: "file-chip").firstMatch)
        capture(app, "files-chips", theme: theme)
    }

    func testFilesDark() {
        files(theme: "dark")
    }

    func testFilesLight() {
        files(theme: "light")
    }

    func testFileStatesDark() {
        fileStates(theme: "dark")
    }

    func testFileStatesLight() {
        fileStates(theme: "light")
    }

    func testFileConfirmDark() {
        fileConfirm(theme: "dark")
    }

    func testFileConfirmLight() {
        fileConfirm(theme: "light")
    }

    func testFileRiskyDark() {
        fileRisky(theme: "dark")
    }

    func testFileRiskyLight() {
        fileRisky(theme: "light")
    }

    func testAttachMenuDark() {
        attachMenu(theme: "dark")
    }

    func testAttachMenuLight() {
        attachMenu(theme: "light")
    }

    func testAttachUnavailableDark() {
        attachUnavailable(theme: "dark")
    }

    func testAttachUnavailableLight() {
        attachUnavailable(theme: "light")
    }

    func testChipsDark() {
        chips(theme: "dark")
    }

    func testChipsLight() {
        chips(theme: "light")
    }
    func testContentFilterDark() { contentFilter(theme: "dark") }
    func testContentFilterLight() { contentFilter(theme: "light") }
}
