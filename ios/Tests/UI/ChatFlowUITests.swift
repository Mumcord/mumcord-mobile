// SPDX-License-Identifier: AGPL-3.0-only

import XCTest

/// Walks through the Chat tab against the fake engine with the conversation of the mockup:
/// reading, writing, replying, mentions, pictures, GIF favourites and a misleading link.
final class ChatFlowUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Connects to Nordlicht and opens the Chat tab.
    private func openChat(_ options: String, tab: String = "Chat", arguments: [String] = []) -> XCUIApplication {
        let app = launchApp("servers," + options, arguments: arguments)
        tapWhenReady(app.element("Connect to Nordlicht"))
        expectAppears(app.row("channel-row", containing: "Lobby"))
        tapWhenReady(app.element(tab))
        expectAppears(app.element("chat-screen"))
        return app
    }

    private func message(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.row("chat-message", containing: text)
    }

    /// The field of the input bar, whatever type the system reports it as.
    private func input(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "chat-input").firstMatch
    }

    func testTheChatShowsTheConversationOfTheChannel() {
        let app = openChat("chat")
        expectAppears(app.element(containing: "# Lobby"))
        expectAppears(message(app, "Evening all! Ready for tonight's session?"))
        expectAppears(message(app, "Always. Here is the map we picked:"))
        expectAppears(message(app, "Rules are here: nordlicht.example/rules"))
        expectAppears(message(app, "@Lea can you host the first round?"))
        expectAppears(message(app, "Sure, give me five minutes."))
        // A picture is part of its message for a screen reader.
        expectAppears(message(app, "Always. Here is the map we picked:, Image"))
        expectAppears(app.row("chat-hint", containing: "Jonas started watch together"))
        expectAppears(app.element("Today"))
        // The header has neither a search nor an info button.
        XCTAssertFalse(app.element("Search").exists)
    }

    func testASentMessageAppearsAndTextThatLooksLikeMarkupStaysText() {
        let app = openChat("chat")
        expectAppears(message(app, "Sure, give me five minutes."))
        typeText("**bold** [a](http://b)", into: input(app))
        tapWhenReady(app.element("chat-send"))
        // The stars and brackets are still there: nothing was read as formatting or as a link.
        expectAppears(message(app, "**bold**"))
        expectAppears(message(app, "[a]("))
        keepScreenshot(of: app, named: "ios-chat-literal-text-dark")
    }

    /// Holds the line of text of a message (the lower half of its row).
    private func hold(_ row: XCUIElement) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(forDuration: 1.2)
    }

    /// The "more" button of the message whose text is `text`: the button over the top end of
    /// its row.
    private func more(_ app: XCUIApplication, of text: String) -> XCUIElement {
        let row = message(app, text)
        revealBelowTheHeader(row, in: app)
        let buttons = app.buttons.matching(identifier: "Message actions").allElementsBoundByIndex
        let match = buttons.first { abs($0.frame.midY - row.frame.minY) < 30 }
        return match ?? app.buttons["Message actions"].firstMatch
    }

    /// The chat opens at its newest message, so an older one can lie under the see-through
    /// header, where XCUITest still calls it hittable but a tap reaches the header instead.
    private func revealBelowTheHeader(_ element: XCUIElement, in app: XCUIApplication) {
        expectAppears(element)
        var swipes = 0
        while element.frame.minY < app.frame.height * 0.25 && swipes < 4 {
            app.swipeDown()
            swipes += 1
            awaitScrollEnd(of: element)
        }
    }

    func testTheActionsOfAMessageStartAReplyWhichCanBeGivenUp() {
        let app = openChat("chat")
        let anna = message(app, "Evening all! Ready for tonight's session?")
        expectAppears(anna)
        // Holding the message opens its actions.
        hold(anna)
        expectAppears(app.element("message-action-reply"))
        expectAppears(app.element(containing: "Message from Anna"))
        // A message of somebody else offers neither "Edit" nor "Delete".
        XCTAssertFalse(app.element("message-action-edit").exists)
        XCTAssertFalse(app.element("message-action-delete").exists)
        tapWhenReady(app.element("message-action-reply"))
        // The reply bar; the words alone are also part of Lea's answer further down.
        expectAppears(app.element("Cancel reply"))
        tapWhenReady(app.element("Cancel reply"))
        expectGone(app.element("Cancel reply"))

        // The button at the end of the message does the same without holding.
        tapWhenReady(more(app, of: "Evening all! Ready for tonight's session?"))
        tapWhenReady(app.element("message-action-reply"))
        expectAppears(app.element("Cancel reply"))
    }

    func testAReactionFromTheQuickRowShowsAChipThatATapTakesBack() {
        let app = openChat("chat")
        let anna = message(app, "Evening all! Ready for tonight's session?")
        expectAppears(anna)
        hold(anna)
        let quick = app.buttons.matching(identifier: "quick-reaction")
        expectAppears(quick.firstMatch)
        quick.firstMatch.tap()
        let chip = app.element("reaction-chip")
        expectAppears(chip)
        XCTAssertEqual(chip.label, "thumbs up, 1 reaction, including you")
        chip.tap()
        expectGone(chip)
    }

    func testThePickerFindsAnEmojiByNameAndReactsWithIt() {
        let app = openChat("chat")
        tapWhenReady(more(app, of: "Evening all! Ready for tonight's session?"))
        tapWhenReady(app.element("quick-reaction-more"))
        let search = app.descendants(matching: .any).matching(identifier: "emoji-picker-search").firstMatch
        typeText("pizza", into: search)
        tapWhenReady(app.buttons["pizza"])
        expectAppears(app.element("reaction-chip"))
        XCTAssertEqual(app.element("reaction-chip").label, "pizza, 1 reaction, including you")
    }

    /// Sends `text` as the user; it can be edited for the next 24 hours.
    private func sendOwn(_ app: XCUIApplication, _ text: String) {
        typeText(text, into: input(app))
        tapWhenReady(app.element("chat-send"))
        expectAppears(message(app, text))
        expectGone(app.element("chat-pending"))
    }

    private func fieldValue(_ app: XCUIApplication) -> String {
        (input(app).value as? String) ?? ""
    }

    private func expectField(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let shows = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: input(app))
        XCTAssertEqual(XCTWaiter().wait(for: [shows], timeout: 10), .completed, "the field shows \(fieldValue(app))", file: file, line: line)
    }

    func testAnOwnMessageIsEditedInTheMessageFieldAndThenShowsEdited() {
        let app = openChat("plain")
        sendOwn(app, "the crahs")
        typeText("typed before", into: input(app))
        tapWhenReady(more(app, of: "the crahs"))
        tapWhenReady(app.element("message-action-edit"))
        expectAppears(app.element("chat-edit-bar"))
        expectAppears(app.element(containing: "Editing message"))
        expectField(app, "the crahs")
        // Pictures cannot be added by editing, and nothing is sent as a new message.
        XCTAssertFalse(app.element("chat-add-image").exists)
        XCTAssertFalse(app.element("chat-send").exists)

        // "Cancel" leaves the message as it was and brings back what was typed before.
        tapWhenReady(app.element("chat-edit-cancel"))
        expectGone(app.element("chat-edit-bar"))
        expectField(app, "typed before")
        XCTAssertFalse(message(app, "(edited)").exists)

        tapWhenReady(more(app, of: "the crahs"))
        tapWhenReady(app.element("message-action-edit"))
        expectAppears(app.element("chat-edit-bar"))
        replaceText(in: input(app), with: "the crash")
        tapWhenReady(app.element("chat-edit-save"))
        expectGone(app.element("chat-edit-bar"))
        expectAppears(message(app, "the crash, (edited)"))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "chat-message").count, 1, "still one message")
        expectField(app, "typed before")
    }

    func testAnOwnMessageIsDeletedAfterTheQuestionAndLeavesMessageDeleted() {
        let app = openChat("plain")
        sendOwn(app, "wrong channel, sorry")
        tapWhenReady(more(app, of: "wrong channel, sorry"))
        tapWhenReady(app.element("message-action-delete"))
        expectAppears(app.element(containing: "Delete this message?"))
        expectAppears(app.element(containing: "It will be removed for everyone who uses Mumcord."))
        // "Cancel" changes nothing.
        tapWhenReady(app.element("message-delete-cancel"))
        expectGone(app.element("message-delete-confirm"))
        expectAppears(message(app, "wrong channel, sorry"))

        hold(message(app, "wrong channel, sorry"))
        tapWhenReady(app.element("message-action-delete"))
        tapWhenReady(app.element("message-delete-confirm"))
        expectAppears(message(app, "Message deleted"))
        XCTAssertFalse(message(app, "wrong channel, sorry").exists)
        // The placeholder keeps the place of the message and offers nothing.
        hold(message(app, "Message deleted"))
        XCTAssertFalse(app.element("message-action-reply").waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Message actions"].exists)
    }

    func testAMessageSomebodyElseEditsOrDeletesChangesInPlace() {
        let app = openChat("chat,chat-changes-live")
        let messages = app.descendants(matching: .any).matching(identifier: "chat-message")
        expectAppears(message(app, "Evening all! Ready for tonight's game?, (edited)"))
        XCTAssertFalse(message(app, "tonight's session").exists)
        let count = messages.count
        expectAppears(message(app, "Message deleted"))
        XCTAssertFalse(message(app, "tonight's game").exists)
        XCTAssertEqual(messages.count, count, "the message keeps its place")
    }

    func testEditIsNotOfferedOnAMessageSentTooLongAgo() {
        // The test setting that shortens the 24 hours an edit is possible.
        let app = openChat("plain", arguments: ["-mumcordEditWindowMs", "1"])
        sendOwn(app, "yesterday's news")
        tapWhenReady(more(app, of: "yesterday's news"))
        expectAppears(app.element("message-action-delete"))
        XCTAssertFalse(app.element("message-action-edit").exists, "deleting has no time limit, editing has")
    }

    func testTypingAnAtSignOffersNamesAndATapCompletesTheMention() {
        let app = openChat("chat")
        expectAppears(message(app, "Sure, give me five minutes."))
        typeText("Hi @", into: input(app))
        let anna = app.row("chat-mention", containing: "@Anna")
        tapWhenReady(anna)
        expectGone(anna)
        let completed = NSPredicate(format: "value CONTAINS %@", "@Anna")
        let done = XCTNSPredicateExpectation(predicate: completed, object: input(app))
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed)
    }

    func testAGifFavouriteIsSentWithATap() {
        let app = openChat("chat")
        tapWhenReady(app.element("chat-add-gif"))
        expectAppears(app.element("Send GIF 6"))
        tapWhenReady(app.element("Send GIF 1"))
        expectGone(app.element("Send GIF 6"))
        expectAppears(message(app, "gifs.example/0.gif"))
    }

    func testAddingAnImageOffersThePhotoLibraryAndTheCamera() {
        let app = openChat("chat")
        tapWhenReady(app.element("chat-add-image"))
        expectAppears(app.element("image-source-library"))
        // The simulator has no camera: the app says so instead of opening one.
        tapWhenReady(app.element("image-source-camera"))
        expectGone(app.element("image-source-library"))
        expectAppears(app.element(containing: "That picture could not be used."))
    }

    func testAPictureOpensLargeAndCloses() {
        let app = openChat("chat")
        let ben = message(app, "Always. Here is the map we picked:")
        expectAppears(ben)
        // The picture is the lower part of the row, under the name and the line of text.
        ben.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.7)).withOffset(CGVector(dx: 150, dy: 0)).tap()
        expectAppears(app.element("Close image"))
        tapWhenReady(app.element("Close image"))
        expectGone(app.element("Close image"))
    }

    func testALinkThatNamesAnotherAddressShowsWhereItReallyGoesFirst() {
        let app = openChat("chat,chat-misleading")
        let mira = message(app, "Rules: nordlicht.example")
        expectAppears(mira)
        // The real host stands next to the link already.
        XCTAssertTrue(mira.label.contains("nordlicht.evil.example"))
        // The link is a few words inside the row; a tap beside it does nothing, so the test
        // tries the places the link can be at until the warning opens.
        let warning = app.element("link-warning")
        let frame = mira.frame
        search: for y in [0.75, 0.5, 0.6, 0.9] {
            for x in [130.0, 170.0, 210.0, 100.0] {
                let point = mira.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
                    .withOffset(CGVector(dx: x, dy: frame.height * y))
                point.tap()
                if warning.waitForExistence(timeout: 1.5) { break search }
            }
        }
        expectAppears(warning)
        expectAppears(app.element(containing: "https://nordlicht.evil.example/rules"))
        tapWhenReady(app.element("Cancel"))
        expectGone(warning)
        // Nothing was opened: the app is still in front.
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testUnreadMessagesShowOnTheTabUntilTheChatIsRead() {
        let app = openChat("chat,chat-unread", tab: "Chat, 2 unread messages")
        expectAppears(message(app, "Sure, give me five minutes."))
        tapWhenReady(app.element("Channels"))
        expectAppears(app.row("channel-row", containing: "Lobby"))
        expectAppears(app.element("Chat"))
        XCTAssertFalse(app.element("Chat, 2 unread messages").exists)
    }

    // MARK: Files (FR-5.110 … FR-5.114)

    func testADownloadStartsOnlyAfterTheConfirmationWhichCanBeGivenUp() {
        let app = openChat("chat,chat-files")
        revealBelowTheHeader(app.element("file-download"), in: app)
        tapWhenReady(app.element("file-download"))
        // The confirmation names the file, its size, the sender and the full checksum.
        expectAppears(app.element("file-confirm-download"))
        expectAppears(app.element(containing: "3f9a2b7c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5dc21e"))
        tapWhenReady(app.element("Cancel"))
        expectGone(app.element("file-confirm-download"))
        tapWhenReady(app.element("file-download"))
        tapWhenReady(app.element("file-confirm-download"))
        expectGone(app.element("file-confirm-download"))
    }

    func testTheAttachMenuOffersFilesInAChannelAndSaysWhyNot() {
        let app = openChat("chat,files-unavailable")
        tapWhenReady(app.element("chat-add-image"))
        expectAppears(app.element("attach-file"))
        expectAppears(app.row("attach-files-note", containing: "allow file sharing"))
    }
}
