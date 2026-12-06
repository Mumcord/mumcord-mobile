// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.e2e

import android.graphics.Bitmap
import android.graphics.Color
import androidx.compose.ui.test.ComposeTimeoutException
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.ViewModelProvider
import androidx.test.espresso.Espresso
import app.mumcord.mobile.MainActivity
import app.mumcord.mobile.TestSettings
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.chat.CHAT_CHANGE_RETRY_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_EDIT_BAR_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_EDIT_SAVE_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_IMAGE_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_LIST_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_MESSAGE_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_PENDING_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_REPLY_BAR_TEST_TAG
import app.mumcord.mobile.ui.chat.CHAT_SEND_TEST_TAG
import app.mumcord.mobile.ui.chat.IMAGE_VIEWER_TEST_TAG
import app.mumcord.mobile.ui.chat.MESSAGE_ACTION_DELETE_TEST_TAG
import app.mumcord.mobile.ui.chat.MESSAGE_ACTION_EDIT_TEST_TAG
import app.mumcord.mobile.ui.chat.MESSAGE_ACTION_REPLY_TEST_TAG
import app.mumcord.mobile.ui.chat.MESSAGE_DELETE_CONFIRM_TEST_TAG
import app.mumcord.mobile.ui.connected.PERSON_ROW_TEST_TAG
import app.mumcord.mobile.ui.servers.SERVER_CONNECT_TEST_TAG
import org.junit.Rule
import org.junit.Test
import java.io.ByteArrayOutputStream

/**
 * The channel chat in the real app against the local test server, with two more people on the
 * host (started by e2e/run.sh): `e2e/chat-peer`, the bridge itself writing as the desktop app
 * does, and `e2e/raw-chat.py`, a foreign client that sends raw script and markup.
 *
 * The first test expects fresh app data; the second one runs after it with the same app data
 * and a new app process, which is what a restart of the app is. e2e/run.sh also checks the
 * second person's report of what the phone wrote.
 */
class ChatFlowTest {
    @get:Rule(order = 0)
    val requireServer = RequireTestServer()

    @get:Rule(order = 1)
    val compose = createAndroidComposeRule<MainActivity>()

    private val app by lazy { AppDriver(compose, requireServer.server) }

    @Test
    fun messagesOfOthersAppearAndThePhonesMessagesReachThem() {
        app.chooseTalkMode()
        app.addServer()
        app.tapConnect()
        app.trustCertificate()
        app.awaitChannels()
        for (person in listOf(PEER_NAME, RAW_NAME)) {
            app.awaitOrFail("$person in the channel list") {
                compose.onAllNodes(hasTestTag(PERSON_ROW_TEST_TAG) and hasText(person)).fetchSemanticsNodes().isNotEmpty()
            }
        }
        // The others wait in the Lobby and write once the phone is there.
        app.joinLobby()
        app.openChatTab()

        // AC-5.16: text, a link, the address of a GIF and a picture of the second person.
        awaitMessage("the second person's text", hasText(PEER_TEXT))
        awaitMessage("the second person's link", hasText(PEER_LINK_TEXT))
        awaitMessage("the second person's GIF link", hasText(PEER_GIF))
        awaitMessage("the second person's picture", hasTestTag(CHAT_IMAGE_TEST_TAG))
        // The picture takes taps only once it is loaded, which on a slow emulator is later
        // than its place in the list appears: tapped again until it opens.
        app.await("the picture on the whole screen") {
            try {
                compose.onNodeWithTag(CHAT_IMAGE_TEST_TAG).performClick()
                compose.waitUntil(OPEN_MILLIS) { app.exists(IMAGE_VIEWER_TEST_TAG) }
            } catch (_: AssertionError) {
                // The picture's place is gone: the viewer covers it, or the list just moved.
            } catch (_: ComposeTimeoutException) {
                // Not open yet; the next round taps again.
            }
            app.exists(IMAGE_VIEWER_TEST_TAG)
        }
        Espresso.pressBack()
        app.await("the chat after closing the picture") { !app.exists(IMAGE_VIEWER_TEST_TAG) }

        // AC-5.16: the message that mentions the phone's user is highlighted.
        awaitMessage(
            "the highlighted mention of the phone's user",
            hasTestTag(CHAT_MESSAGE_TEST_TAG) and hasStateDescription(MENTIONS_YOU) and hasText(MENTION_TEXT, substring = true),
        )

        // AC-5.17: raw script and markup of a foreign client is shown as harmless text. The
        // escaped part must come out as the characters it stands for, not as formatting.
        awaitMessage("the raw message's text", hasText(RAW_MARKER, substring = true))
        awaitMessage("the raw message's escaped markup as plain characters", hasText(RAW_ESCAPED, substring = true))
        awaitMessage("the text inside the raw message's markup", hasText(RAW_BOLD, substring = true))

        // The other way round: text, a link, the address of a GIF and a picture from the phone.
        send(PHONE_TEXT)
        send(PHONE_LINK_TEXT)
        send(PHONE_GIF)
        val sentBefore = ownImages()
        compose.runOnUiThread {
            ViewModelProvider(compose.activity, AppViewModel.Factory)[AppViewModel::class.java]
                .chat.sendImage(picture(), "image/png")
        }
        app.await("the phone's picture in the chat") { ownImages() > sentBefore && !app.exists(CHAT_PENDING_TEST_TAG) }
        awaitMessage("the phone's own text", hasText(PHONE_TEXT))

        editAndDelete()

        app.disconnect()
    }

    /**
     * AC-5.45: the phone edits and deletes an own message, and a message the second person
     * edits and deletes changes on the phone in the same way. The second person does one step
     * for each of the phone's (see `e2e/chat-peer`), and `e2e/run.sh` checks what it received.
     */
    private fun editAndDelete() {
        send(PHONE_TYPO)
        openActions(PHONE_TYPO)
        compose.onNodeWithTag(MESSAGE_ACTION_EDIT_TEST_TAG).performClick()
        app.await("the message's text in the message field") {
            app.exists(CHAT_EDIT_BAR_TEST_TAG) &&
                compose.onAllNodes(hasSetTextAction() and hasText(PHONE_TYPO)).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNode(hasSetTextAction()).performTextReplacement(PHONE_FIXED)
        compose.onNodeWithTag(CHAT_EDIT_SAVE_TEST_TAG).performClick()
        awaitMessage("the phone's edited message with \"(edited)\"", edited(PHONE_FIXED))
        app.await("the edit to be out") { !app.exists(CHAT_CHANGE_RETRY_TEST_TAG) }

        // The second person writes a note once it has the phone's edit.
        awaitMessage("the second person's note", hasText(PEER_NOTE))
        // A message of somebody else offers neither "Edit" nor "Delete".
        openActions(PEER_NOTE)
        check(!app.exists(MESSAGE_ACTION_EDIT_TEST_TAG) && !app.exists(MESSAGE_ACTION_DELETE_TEST_TAG)) {
            "a message of somebody else offers Edit or Delete"
        }
        // "Reply" is what it offers; the reply is given up again.
        compose.onNodeWithTag(MESSAGE_ACTION_REPLY_TEST_TAG).performClick()
        app.await("the reply bar") { app.exists(CHAT_REPLY_BAR_TEST_TAG) && !app.exists(MESSAGE_ACTION_REPLY_TEST_TAG) }
        compose.onNodeWithContentDescription(CANCEL_REPLY).performClick()
        app.await("the reply to be given up") { !app.exists(CHAT_REPLY_BAR_TEST_TAG) }

        // After the time an edit is possible, shortened here, only "Delete" is left.
        TestSettings.editWindowMs = 1
        try {
            openActions(PHONE_FIXED)
            check(!app.exists(MESSAGE_ACTION_EDIT_TEST_TAG)) { "Edit is still offered after the time for it" }
        } finally {
            TestSettings.editWindowMs = null
        }
        // Deleting asks first and leaves "Message deleted" in place of the message.
        compose.onNodeWithTag(MESSAGE_ACTION_DELETE_TEST_TAG).performClick()
        app.await("the question before deleting") { app.exists(MESSAGE_DELETE_CONFIRM_TEST_TAG) }
        compose.onNodeWithTag(MESSAGE_DELETE_CONFIRM_TEST_TAG).performClick()
        app.await("\"Message deleted\" in place of the phone's message") { deletedMessages() == 1 && !shows(PHONE_FIXED) }

        // The second person edits its note once it has the phone's deletion, and deletes it
        // when the phone asks: both change the message in place.
        awaitMessage("the second person's edited note with \"(edited)\"", edited(PEER_NOTE_EDITED))
        send(PHONE_DONE)
        app.await("\"Message deleted\" in place of the second person's note") { deletedMessages() == 2 && !shows(PEER_NOTE) }
    }

    /** A message that shows [text] and the marker of an edited message. */
    private fun edited(text: String): SemanticsMatcher =
        hasTestTag(CHAT_MESSAGE_TEST_TAG) and hasText(text, substring = true) and hasText(EDITED_MARKER, substring = true)

    private fun shows(text: String): Boolean =
        compose.onAllNodes(hasTestTag(CHAT_MESSAGE_TEST_TAG) and hasText(text, substring = true)).fetchSemanticsNodes().isNotEmpty()

    private fun deletedMessages(): Int =
        compose.onAllNodes(hasTestTag(CHAT_MESSAGE_TEST_TAG) and hasText(MESSAGE_DELETED)).fetchSemanticsNodes().size

    /** Holds the message that shows [text] until its actions are open. */
    private fun openActions(text: String) {
        val message = hasTestTag(CHAT_MESSAGE_TEST_TAG) and hasText(text, substring = true)
        awaitMessage("the message \"$text\"", message)
        compose.onNode(message).performTouchInput { longClick() }
        app.await("the actions of \"$text\"") { app.exists(MESSAGE_ACTION_REPLY_TEST_TAG) }
    }

    @Test
    fun theHistoryIsStillThereAfterTheAppWasKilledAndStartedAgain() {
        // The same app data, a new process: the server is saved and its certificate trusted.
        app.awaitOrFail("the saved server after the restart") { app.exists(SERVER_CONNECT_TEST_TAG) }
        app.tapConnect()
        app.awaitChannels()
        app.joinLobby()
        app.openChatTab()

        // AC-5.19: what was received and what was sent before the restart.
        awaitMessage("the second person's text from before the restart", hasText(PEER_TEXT))
        awaitMessage("the phone's own text from before the restart", hasText(PHONE_TEXT))
        awaitMessage("the phone's own link from before the restart", hasText(PHONE_LINK_TEXT))
        awaitMessage("the raw message from before the restart", hasText(RAW_MARKER, substring = true))
        awaitMessage("a picture from before the restart", hasTestTag(CHAT_IMAGE_TEST_TAG))

        app.disconnect()
    }

    /** Waits for a message in the chat, scrolling the list to it when it is not on screen. */
    private fun awaitMessage(what: String, matcher: SemanticsMatcher) = app.await(what) {
        try {
            compose.onNodeWithTag(CHAT_LIST_TEST_TAG).performScrollToNode(matcher)
            true
        } catch (_: AssertionError) {
            false
        }
    }

    private fun send(text: String) {
        compose.onNode(hasSetTextAction()).performTextInput(text)
        compose.onNodeWithTag(CHAT_SEND_TEST_TAG).performClick()
        awaitMessage("the sent message \"$text\"", hasText(text))
        app.await("\"$text\" to be out") { !app.exists(CHAT_PENDING_TEST_TAG) }
    }

    private fun ownImages(): Int = compose.onAllNodes(hasTestTag(CHAT_IMAGE_TEST_TAG)).fetchSemanticsNodes().size

    /** A small picture, as the photo picker would hand it to the app. */
    private fun picture(): ByteArray {
        val bitmap = Bitmap.createBitmap(32, 24, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.MAGENTA) }
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    private companion object {
        /** How long one tap on the picture is given to open it before it is tapped again. */
        const val OPEN_MILLIS = 3_000L

        /** The names `e2e/chat-peer` and `e2e/raw-chat.py` connect with, and what they write. */
        const val PEER_NAME = "e2e-peer"
        const val RAW_NAME = "e2e-raw"
        const val PEER_TEXT = "Hello from the desk"
        const val PEER_LINK_TEXT = "Rules are here: https://nordlicht.example/rules"
        const val PEER_GIF = "https://gifs.example/party.gif"
        const val MENTION_TEXT = "@${AppDriver.USER_NAME} can you host the first round?"
        const val MENTIONS_YOU = "Mentions you"
        const val RAW_MARKER = "raw-marker"
        const val RAW_ESCAPED = "<i>not italic</i>"
        const val RAW_BOLD = "raw-bold"

        /** What the phone writes; e2e/run.sh looks for it in the second person's report. */
        const val PHONE_TEXT = "Hello from the phone"
        const val PHONE_LINK_TEXT = "Look: https://phone.example/page"
        const val PHONE_GIF = "https://gifs.example/phone.gif"

        /** AC-5.45: what the phone writes, corrects and deletes, and what `e2e/chat-peer` does in return. */
        const val PHONE_TYPO = "A tpyo, fixed"
        const val PHONE_FIXED = "A typo, fixed"
        const val PHONE_DONE = "Got it"
        const val PEER_NOTE = "A note from the desk"
        const val PEER_NOTE_EDITED = "A note from the desk, corrected"
        const val EDITED_MARKER = "(edited)"
        const val CANCEL_REPLY = "Cancel reply"
        const val MESSAGE_DELETED = "Message deleted"
    }
}
