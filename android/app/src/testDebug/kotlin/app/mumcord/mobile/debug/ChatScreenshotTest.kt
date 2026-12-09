// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.debug

import android.graphics.drawable.GradientDrawable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.ContentBlock
import app.mumcord.mobile.bridge.EditOffer
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileChip
import app.mumcord.mobile.bridge.FileChipState
import app.mumcord.mobile.bridge.FileDownloadBlock
import app.mumcord.mobile.bridge.FileFailure
import app.mumcord.mobile.bridge.FileSharingUnavailable
import app.mumcord.mobile.bridge.FileUnavailableReason
import app.mumcord.mobile.bridge.OwnShare
import app.mumcord.mobile.bridge.GifFavourite
import app.mumcord.mobile.bridge.ImageRef
import app.mumcord.mobile.bridge.LinkKind
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.PendingChange
import app.mumcord.mobile.bridge.PendingChangeKind
import app.mumcord.mobile.bridge.PendingChangeState
import app.mumcord.mobile.bridge.ReplyQuote
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.session.MOCKUP_ANNA
import app.mumcord.mobile.session.MOCKUP_BEN
import app.mumcord.mobile.session.MOCKUP_JONAS
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.MOCKUP_MIRA
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.SessionState
import app.mumcord.mobile.session.UnsupportedHint
import app.mumcord.mobile.session.UnsupportedKind
import app.mumcord.mobile.session.chatMessage
import app.mumcord.mobile.session.fileCard
import app.mumcord.mobile.session.fold
import app.mumcord.mobile.session.messageContent
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.span
import app.mumcord.mobile.session.withHint
import app.mumcord.mobile.ui.chat.AttachPhase
import app.mumcord.mobile.ui.chat.AttachedFile
import app.mumcord.mobile.ui.chat.ChatImageLoader
import app.mumcord.mobile.ui.chat.ChatImageSource
import app.mumcord.mobile.ui.chat.ChatLocal
import app.mumcord.mobile.ui.chat.EditAction
import app.mumcord.mobile.ui.chat.MessageActions
import app.mumcord.mobile.ui.chat.editing
import app.mumcord.mobile.ui.chat.ChatOverlays
import app.mumcord.mobile.ui.chat.ChatSheetKind
import app.mumcord.mobile.ui.chat.LoadedImage
import app.mumcord.mobile.ui.chat.ReplyTarget
import app.mumcord.mobile.ui.chat.chatUiState
import app.mumcord.mobile.ui.connected.ConnectedController
import app.mumcord.mobile.ui.connected.ConnectedLocal
import app.mumcord.mobile.ui.connected.ConnectedShell
import app.mumcord.mobile.ui.connected.ConnectedTab
import app.mumcord.mobile.ui.connected.connectedUiState
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.time.ZoneOffset

/**
 * Draws the Chat tab in both themes at the size of the mockups, with the conversation of mockup
 * `07-channel-chat` and the favourites of `08-gif-favourites`.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(qualifiers = PHONE_QUALIFIERS)
class ChatScreenshotTest {
    @get:Rule
    val composeRule = createComposeRule()

    // The status bar and home indicator areas of the mockup's phone.
    private val top = WindowInsets(top = 47.dp)
    private val bottom = WindowInsets(bottom = 34.dp)

    private val scope = CoroutineScope(Dispatchers.Unconfined)

    // Nothing is tapped in a screenshot, so the engine is never asked for.
    private val repository = SessionRepository({ error("no engine in screenshots") }, scope, Dispatchers.Unconfined, log = {})
    private val actions = ConnectedController(repository, scope)
    private val chatActions = screenshotChatController(repository, scope)
    private val messagesTab = ScreenshotMessages(repository, actions, scope)
    private val more = ScreenshotMore(repository, actions, scope)

    private val lobby = ChatId.Channel(MOCKUP_LOBBY)

    private val session = listOf(
        BridgeEvent.ConnectionChanged(ConnectionState.Connected),
        BridgeEvent.ServerSynced(mockupServer()),
    ).fold(SessionState()) { state, event -> state.fold(event) }
        .withHint(UnsupportedHint(1, "Jonas", UnsupportedKind.WatchTogether))

    /** The pictures of the mockups are colour gradients; the loader draws the same ones. */
    private val gradients = listOf(
        intArrayOf(0xFF3B2F8F.toInt(), 0xFFD0607F.toInt()),
        intArrayOf(0xFF0E6F78.toInt(), 0xFF7A3FA0.toInt()),
        intArrayOf(0xFF7A3FA0.toInt(), 0xFFE0905A.toInt()),
        intArrayOf(0xFFD0607F.toInt(), 0xFF3B2F8F.toInt()),
        intArrayOf(0xFF2F6F4F.toInt(), 0xFF3B2F8F.toInt()),
        intArrayOf(0xFFE0905A.toInt(), 0xFF7A3FA0.toInt()),
    )
    private val favourites = gradients.indices.map { GifFavourite("https://gifs.example/$it.gif", addedAtMs = 0, lastUsedAtMs = 0) }

    private val loader = ChatImageLoader { source, _, _ ->
        val (colours, width, height) = when (source) {
            is ChatImageSource.Embedded ->
                Triple(intArrayOf(0xFF3B2F8F.toInt(), 0xFF7A3FA0.toInt(), 0xFFD0607F.toInt()), source.width, source.height)
            is ChatImageSource.Remote -> Triple(gradients[favourites.indexOfFirst { it.url == source.url }], 400, 400)
        }
        val drawable = GradientDrawable(GradientDrawable.Orientation.TL_BR, colours).apply { setSize(width, height) }
        LoadedImage(drawable, width, height)
    }

    private fun at(hour: Int, minute: Int): Long =
        MOCKUP_DAY.atTime(hour, minute).toInstant(ZoneOffset.UTC).toEpochMilli()

    private fun message(id: String, name: String, session: UInt, minute: Int, text: String): ChatMessage =
        chatMessage(id, lobby, name, session, sentAtMs = at(18, minute), content = messageContent(text))

    private val annaAsks = message("m4", "Anna", MOCKUP_ANNA, 48, "").let { message ->
        message.copy(
            mentionsMe = true,
            content = messageContent(
                blocks = listOf(
                    ContentBlock.Paragraph(listOf(span("@Lea").copy(mention = true), span(" can you host the first round?"))),
                ),
            ),
            quote = ReplyQuote("Anna", "can you host the first round?"),
        )
    }

    private val messages = listOf(
        message("m1", "Anna", MOCKUP_ANNA, 42, "Evening all! Ready for tonight's session?"),
        message("m2", "Ben", MOCKUP_BEN, 44, "").let { message ->
            message.copy(
                content = messageContent(
                    blocks = listOf(
                        ContentBlock.Paragraph(listOf(span("Always. Here is the map we picked:"))),
                        ContentBlock.Image(ImageRef.Embedded("map", "image/png", 400u, 225u, 1000u, animated = false)),
                    ),
                ),
            )
        },
        message("m3", "Mira", MOCKUP_MIRA, 46, "").let { message ->
            message.copy(
                content = messageContent(
                    blocks = listOf(
                        ContentBlock.Paragraph(
                            listOf(
                                span("Rules are here: "),
                                span("nordlicht.example/rules").copy(
                                    link = SafeLink("https://nordlicht.example/rules", "nordlicht.example", LinkKind.WEB, misleading = false),
                                ),
                            ),
                        ),
                    ),
                ),
            )
        },
        annaAsks,
        chatMessage("m5", lobby, "Lea", own = true, sentAtMs = at(18, 49), content = messageContent("Sure, give me five minutes."))
            .let { it.copy(content = it.content.copy(reply = annaAsks.quote)) },
    )

    private val chat = ChatLocal(chat = lobby, messages = messages)

    // Edited and deleted messages (FR-5.121): an edit by somebody else, a deleted message with a
    // reply to it, an own edited message and an own edit that was not sent yet.
    private val ownEdited = chatMessage(
        "m5",
        lobby,
        "Lea",
        own = true,
        sentAtMs = at(18, 49),
        content = messageContent("Sure, give me ten minutes."),
        edit = EditOffer.Text("Sure, give me ten minutes."),
        editedAtMs = at(18, 50),
    ).let { it.copy(content = it.content.copy(reply = annaAsks.quote), quote = ReplyQuote("Lea", "Sure, give me ten minutes.")) }

    private val changes = ChatLocal(
        chat = lobby,
        messages = listOf(
            messages[0].copy(editedAtMs = at(18, 43)),
            message("m2", "Ben", MOCKUP_BEN, 44, "").copy(
                deleted = true,
                content = messageContent(blocks = emptyList()),
                quoteKeys = listOf("ben-map"),
            ),
            message("m3", "Mira", MOCKUP_MIRA, 46, "Looks good to me.").let {
                it.copy(content = it.content.copy(reply = ReplyQuote("Ben", "Always. Here is the map we picked:")), replyKey = "ben-map")
            },
            annaAsks,
            ownEdited,
            chatMessage(
                "m6",
                lobby,
                "Lea",
                own = true,
                sentAtMs = at(18, 51),
                content = messageContent("We start at nine."),
                edit = EditOffer.Text("We start at nine."),
                pendingChange = PendingChange(PendingChangeKind.EDIT, PendingChangeState.WAITING),
            ),
        ),
    )

    // File sharing (FR-5.110 … FR-5.114). No mobile mockup exists; the cards follow the desktop's
    // mockups 2 … 5 in the phone's design system.
    private val hourMs = 60 * 60 * 1000L
    private val fileChat = ChatLocal(
        chat = lobby,
        messages = listOf(
            messages[0],
            chatMessage(
                "f1",
                lobby,
                "Anna",
                MOCKUP_ANNA,
                sentAtMs = at(18, 50),
                file = fileCard(shareId = "a", name = "raid-recording.mp4", size = 48_200_000, senderName = "Anna"),
            ),
            chatMessage(
                "f2",
                lobby,
                "Ben",
                MOCKUP_BEN,
                sentAtMs = at(18, 51),
                file = fileCard(
                    shareId = "b",
                    name = "map-pack.zip",
                    size = 120_000_000,
                    senderName = "Ben",
                    state = FileCardState.Downloading(74_400_000u, 4_100_000u),
                ),
            ),
            chatMessage(
                "f3",
                lobby,
                "Mira",
                MOCKUP_MIRA,
                sentAtMs = at(18, 52),
                file = fileCard(shareId = "c", name = "rules.pdf", size = 830_000, senderName = "Mira", state = FileCardState.Done),
            ),
        ),
    )

    private val fileStates = ChatLocal(
        chat = lobby,
        messages = listOf(
            chatMessage(
                "g1",
                lobby,
                "Lea",
                own = true,
                sentAtMs = at(18, 53),
                file = fileCard(
                    shareId = "d",
                    name = "holiday-clip.mp4",
                    size = 31_500_000,
                    senderName = "Lea",
                    own = true,
                    expiresAtMs = System.currentTimeMillis() + 23 * hourMs,
                    share = OwnShare(true, null, listOf("Anna", "Ben"), "Mira", 41u, 1u),
                ),
            ),
            chatMessage(
                "g2",
                lobby,
                "Jonas",
                MOCKUP_JONAS,
                sentAtMs = at(18, 54),
                file = fileCard(
                    shareId = "e",
                    name = "notes.txt",
                    size = 2_000,
                    senderName = "Jonas",
                    state = FileCardState.Failed(FileFailure.Stalled),
                ),
            ),
            chatMessage(
                "g3",
                lobby,
                "Anna",
                MOCKUP_ANNA,
                sentAtMs = at(18, 55),
                file = fileCard(
                    shareId = "f",
                    name = "photos.zip",
                    size = 300_000_000,
                    senderName = "Anna",
                    state = FileCardState.Unavailable(FileUnavailableReason.SENDER_OFFLINE),
                ),
            ),
            chatMessage(
                "g4",
                lobby,
                "Ben",
                MOCKUP_BEN,
                sentAtMs = at(18, 56),
                file = fileCard(
                    shareId = "g",
                    name = "song.mp3",
                    size = 6_000_000,
                    senderName = "Ben",
                    downloadBlock = FileDownloadBlock.Unavailable(FileSharingUnavailable.NO_RELAY),
                ),
            ),
        ),
    )

    private fun files(dark: Boolean) = capture("android-files-cards", dark, fileChat, session.copy(hints = emptyList()))

    private fun fileStates(dark: Boolean) = capture("android-files-states", dark, fileStates, session.copy(hints = emptyList()))

    private fun fileConfirm(dark: Boolean) = capture(
        "android-files-confirm",
        dark,
        fileChat.copy(downloadAsk = "a", onMobileData = true),
        session.copy(hints = emptyList()),
    )

    private fun fileRisky(dark: Boolean) = capture(
        "android-files-risky",
        dark,
        fileChat.copy(
            messages = fileChat.messages + chatMessage(
                "f4",
                lobby,
                "Jonas",
                MOCKUP_JONAS,
                sentAtMs = at(18, 57),
                file = fileCard(shareId = "r", name = "setup.exe", size = 4_000_000, senderName = "Jonas", risky = true),
            ),
            downloadAsk = "r",
        ),
        session.copy(hints = emptyList()),
    )

    private fun attachMenu(dark: Boolean) = capture(
        "android-files-attach",
        dark,
        chat.copy(sheet = ChatSheetKind.ImageSource, onMobileData = true),
        session.copy(hints = emptyList()),
    )

    private fun attachUnavailable(dark: Boolean) = capture(
        "android-files-attach-unavailable",
        dark,
        chat.copy(sheet = ChatSheetKind.ImageSource, filesUnavailable = FileSharingUnavailable.RELAY_NO_FILES),
        session.copy(hints = emptyList()),
    )

    private fun chips(dark: Boolean) = capture(
        "android-files-chips",
        dark,
        chat.copy(
            onMobileData = true,
            attached = listOf(
                AttachedFile(3, "backup.iso", 3_000_000_000, AttachPhase.TooLarge),
                AttachedFile(1, "holiday-clip.mp4", 31_500_000, AttachPhase.Chip(FileChip(1u, "holiday-clip.mp4", 31_500_000u, FileChipState.Ready))),
                AttachedFile(2, "raid-recording.mov", 950_000_000, AttachPhase.Chip(FileChip(2u, "raid-recording.mov", 950_000_000u, FileChipState.Checking(400u, 1000u)))),
            ),
        ),
        session.copy(hints = emptyList()),
    )

    @Test fun filesDark() = files(dark = true)

    @Test fun filesLight() = files(dark = false)

    @Test fun fileStatesDark() = fileStates(dark = true)

    @Test fun fileStatesLight() = fileStates(dark = false)

    @Test fun fileConfirmDark() = fileConfirm(dark = true)

    @Test fun fileConfirmLight() = fileConfirm(dark = false)

    @Test fun fileRiskyDark() = fileRisky(dark = true)

    @Test fun fileRiskyLight() = fileRisky(dark = false)

    @Test fun attachMenuDark() = attachMenu(dark = true)

    @Test fun attachMenuLight() = attachMenu(dark = false)

    @Test fun attachUnavailableDark() = attachUnavailable(dark = true)

    @Test fun attachUnavailableLight() = attachUnavailable(dark = false)

    @Test fun chipsDark() = chips(dark = true)

    @Test fun chipsLight() = chips(dark = false)

    @After
    fun tearDown() = scope.cancel()

    private fun capture(name: String, dark: Boolean, local: ChatLocal, session: SessionState = this.session) =
        composeRule.captureScreenshot("$name-${if (dark) "dark" else "light"}") {
            val state = checkNotNull(connectedUiState(session, ConnectedLocal(tab = ConnectedTab.Chat), "Nordlicht"))
            val chatState = checkNotNull(chatUiState(session, local, "Nordlicht", ZoneOffset.UTC))
            val environment = screenshotChatEnvironment(loader)
            MumcordTheme(darkTheme = dark) {
                Box(Modifier.fillMaxSize()) {
                    ConnectedShell(
                        state,
                        actions,
                        onDisconnect = {},
                        onMicrophone = {},
                        chat = chatState,
                        chatBadge = 0,
                        chatActions = chatActions,
                        chatEnvironment = environment,
                        messages = messagesTab.state(session),
                        messagesActions = messagesTab.actions,
                        conversation = null,
                        conversationActions = messagesTab.conversationActions,
                        more = more.state(session),
                        moreActions = more.actions,
                        onNotificationSettings = {},
                        onIdentities = {},
                        topInsets = top,
                        bottomInsets = bottom,
                    )
                    ChatOverlays(chatState, chatActions, loader, environment.images, top, bottom)
                }
            }
        }

    private fun chat(dark: Boolean, name: String = "android-chat") = capture(name, dark, chat)

    private fun gifFavourites(dark: Boolean) =
        capture("android-gif-favourites", dark, chat.copy(sheet = ChatSheetKind.Gifs, gifs = favourites))

    // No mockup exists for the states below; they are built from the design system.
    private fun reply(dark: Boolean) = capture(
        "android-chat-reply",
        dark,
        chat.copy(reply = ReplyTarget(annaAsks.id, annaAsks.quote), draft = "On it", cursor = 5),
    )

    private fun mentionAutocomplete(dark: Boolean) = capture(
        "android-chat-mention-autocomplete",
        dark,
        chat.copy(
            draft = "Thanks @",
            cursor = 8,
            mentions = listOf(
                MentionCandidate(MOCKUP_ANNA, "Anna"),
                MentionCandidate(MOCKUP_BEN, "Ben"),
                MentionCandidate(MOCKUP_MIRA, "Mira"),
                MentionCandidate(MOCKUP_JONAS, "Jonas"),
            ),
        ),
    )

    private fun linkWarning(dark: Boolean) = capture(
        "android-chat-link-warning",
        dark,
        chat.copy(linkWarning = SafeLink("https://nordlicht.evil.example/rules", "nordlicht.evil.example", LinkKind.WEB, misleading = true)),
    )

    private fun imageViewer(dark: Boolean) = capture(
        "android-chat-image-viewer",
        dark,
        chat.copy(viewer = ChatImageSource.Embedded(lobby, "m2", "map", 400, 225)),
    )

    private fun empty(dark: Boolean) =
        capture("android-chat-empty", dark, ChatLocal(chat = lobby), session.copy(hints = emptyList()))

    private fun changes(dark: Boolean) = capture("android-chat-changes", dark, changes)

    private fun messageActions(dark: Boolean) =
        capture("android-chat-message-actions", dark, changes.copy(actions = MessageActions(ownEdited.id, EditAction.Offered)))

    private fun editing(dark: Boolean) = capture("android-chat-editing", dark, changes.editing(ownEdited))

    private fun deleteQuestion(dark: Boolean) = capture("android-chat-delete", dark, changes.copy(deleteAsk = ownEdited.id))

    @Test fun changesDark() = changes(dark = true)

    @Test fun changesLight() = changes(dark = false)

    @Test fun messageActionsDark() = messageActions(dark = true)

    @Test fun messageActionsLight() = messageActions(dark = false)

    @Test fun editingDark() = editing(dark = true)

    @Test fun editingLight() = editing(dark = false)

    @Test fun deleteQuestionDark() = deleteQuestion(dark = true)

    @Test fun deleteQuestionLight() = deleteQuestion(dark = false)

    @Test fun chatDark() = chat(dark = true)

    @Test fun chatLight() = chat(dark = false)

    // "Hide offensive words" on (FR-5.151): the messages and a name as the bridge masks them.
    // No mockup.
    private fun masked(dark: Boolean) = capture(
        "android-chat-content-filter",
        dark,
        ChatLocal(
            chat = lobby,
            messages = listOf(
                message("m1", "Anna", MOCKUP_ANNA, 42, "Evening all! Ready for tonight's session?"),
                message("m2", "Ben", MOCKUP_BEN, 44, "Lost again, this map is s***. What the f***?"),
                message("m3", "S*******", MOCKUP_JONAS, 45, "Calm down, it is only a game."),
                chatMessage("m4", lobby, "Lea", own = true, sentAtMs = at(18, 47), content = messageContent("Rematch in five minutes?")),
            ),
        ),
    )

    @Test fun maskedDark() = masked(dark = true)

    @Test fun maskedLight() = masked(dark = false)

    @Test fun gifFavouritesDark() = gifFavourites(dark = true)

    @Test fun gifFavouritesLight() = gifFavourites(dark = false)

    @Test fun replyDark() = reply(dark = true)

    @Test fun replyLight() = reply(dark = false)

    @Test fun mentionAutocompleteDark() = mentionAutocomplete(dark = true)

    @Test fun mentionAutocompleteLight() = mentionAutocomplete(dark = false)

    @Test fun linkWarningDark() = linkWarning(dark = true)

    @Test fun linkWarningLight() = linkWarning(dark = false)

    @Test fun imageViewerDark() = imageViewer(dark = true)

    @Test fun imageViewerLight() = imageViewer(dark = false)

    @Test fun emptyDark() = empty(dark = true)

    @Test fun emptyLight() = empty(dark = false)

    // AC-5.33: the system font size at 200 %, checked for clipped text and by the accessibility checks.
    @Config(fontScale = 2f)
    @Test
    fun chatLargeTextDark() = chat(dark = true, name = "android-large-text-chat")

    @Config(fontScale = 2f)
    @Test
    fun chatLargeTextLight() = chat(dark = false, name = "android-large-text-chat")
}
