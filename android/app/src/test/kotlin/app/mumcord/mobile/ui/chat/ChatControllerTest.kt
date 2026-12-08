// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.BridgeException
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.ContentBlock
import app.mumcord.mobile.bridge.ChatLimits
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.GifFavourite
import app.mumcord.mobile.bridge.LinkKind
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.PendingChangeKind
import app.mumcord.mobile.bridge.ReplyQuote
import app.mumcord.mobile.bridge.SafeLink
import app.mumcord.mobile.session.FAKE_EMOJI
import app.mumcord.mobile.session.FakeEmojiData
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.reaction
import app.mumcord.mobile.session.MOCKUP_ANNA
import app.mumcord.mobile.session.MOCKUP_GAMING
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.chatMessage
import app.mumcord.mobile.session.messageContent
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.connected.ConnectedTab
import app.mumcord.mobile.ui.connected.FakeMicrophoneAccess
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The Chat tab's actions through the view model, against the fake engine. */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatControllerTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val lobby = ChatId.Channel(MOCKUP_LOBBY)
    private val gaming = ChatId.Channel(MOCKUP_GAMING)

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun history(chat: ChatId, count: Int): List<ChatMessage> =
        (0 until count).map { chatMessage("m$it", chat, "Anna", MOCKUP_ANNA, sentAtMs = it * 1000L) }

    /** A view model that is already connected to the mockup server; the user is Lea in the Lobby. */
    private fun TestScope.connected(configure: (FakeEngine) -> Unit = {}): AppViewModel {
        val repository = SessionRepository(
            engineFactory = { listener ->
                FakeEngine(listener, mockupServer(), servers = listOf(savedServer(1, "Nordlicht")))
                    .also(configure)
                    .also { engine = it }
            },
            scope = backgroundScope,
            engineDispatcher = dispatcher,
            log = {},
        )
        return AppViewModel(
            repository,
            DoneSetup,
            FakeLocalNetworkGateway(),
            FakeMicrophoneAccess(),
            io = dispatcher,
            emojiData = FakeEmojiData,
        ).also { viewModel ->
            backgroundScope.launch { viewModel.uiState.collect() }
            backgroundScope.launch { viewModel.chatState.collect() }
            backgroundScope.launch { viewModel.chatBadge.collect() }
            runCurrent()
            viewModel.connect(1)
            runCurrent()
        }
    }

    /** The Chat tab is selected and the app is in front. */
    private fun TestScope.openChatTab(viewModel: AppViewModel) {
        viewModel.connected.selectTab(ConnectedTab.Chat)
        viewModel.chat.setResumed(true)
        runCurrent()
    }

    private val AppViewModel.chatUi get() = chatState.value!!
    private val AppViewModel.chatLocal get() = chat.local.value

    private fun incoming(id: String, chat: ChatId = lobby) = chatMessage(id, chat, "Anna", MOCKUP_ANNA, sentAtMs = 1_000_000)

    // ----- content filter -----

    private fun AppViewModel.shownText(id: String): String =
        chatLocal.messages.first { it.id == id }.content.blocks.filterIsInstance<ContentBlock.Paragraph>()
            .joinToString { block -> block.spans.joinToString("") { it.text } }

    @Test
    fun turningTheContentFilterOnOrOffReadsTheOpenChatAgainAndKeepsTheDraft() = runTest(dispatcher) {
        val viewModel = connected {
            it.messages[lobby] = mutableListOf(chatMessage("m1", lobby, "Anna", MOCKUP_ANNA, content = messageContent("what a zonk day")))
        }
        openChatTab(viewModel)
        viewModel.chat.changeDraft("half typed", 10)
        assertEquals("Off after a fresh install", "what a zonk day", viewModel.shownText("m1"))

        viewModel.more.setHideOffensiveWords(true)
        runCurrent()
        assertEquals("No own word yet", "what a zonk day", viewModel.shownText("m1"))
        viewModel.more.openOwnWords()
        viewModel.more.changeWordDraft("Zonk")
        viewModel.more.addOwnWord()
        runCurrent()
        assertEquals(ContentFilterSettings(enabled = true, ownWords = listOf("Zonk")), engine.contentFilter)
        assertEquals("what a z*** day", viewModel.shownText("m1"))
        assertEquals("half typed", viewModel.chatLocal.draft)

        viewModel.more.setHideOffensiveWords(false)
        runCurrent()
        assertEquals("The original comes back", "what a zonk day", viewModel.shownText("m1"))
    }

    // ----- history -----

    @Test
    fun connectingShowsTheNewestPageOfTheCurrentChannelsChat() = runTest(dispatcher) {
        val viewModel = connected { it.messages[lobby] = history(lobby, 120).toMutableList() }
        assertEquals(lobby, viewModel.chatUi.chat)
        assertEquals("Lobby", viewModel.chatUi.title)
        assertEquals(50, viewModel.chatLocal.messages.size)
        assertEquals("m119", viewModel.chatLocal.messages.last().id)
        assertTrue(viewModel.chatUi.hasMore)
        assertFalse(viewModel.chatUi.loading)
    }

    @Test
    fun readingBackLoadsOlderPagesUntilTheHistoryEnds() = runTest(dispatcher) {
        val viewModel = connected { it.messages[lobby] = history(lobby, 120).toMutableList() }
        val firstJump = viewModel.chatLocal.scrollToken

        viewModel.chat.loadOlder()
        assertTrue(viewModel.chatLocal.loadingOlder)
        viewModel.chat.loadOlder()
        runCurrent()
        assertEquals("asking twice reads the page once", 100, viewModel.chatLocal.messages.size)
        assertEquals("m20", viewModel.chatLocal.messages.first().id)
        assertFalse(viewModel.chatUi.historyStart)

        viewModel.chat.loadOlder()
        runCurrent()
        assertEquals((0 until 120).map { "m$it" }, viewModel.chatLocal.messages.map { it.id })
        assertFalse(viewModel.chatUi.hasMore)
        assertTrue(viewModel.chatUi.historyStart)
        assertEquals("the list never jumps while reading back", firstJump, viewModel.chatLocal.scrollToken)

        viewModel.chat.loadOlder()
        runCurrent()
        assertEquals(120, viewModel.chatLocal.messages.size)
    }

    @Test
    fun joiningAnotherChannelSwitchesTheChatAndKeepsWhatWasTyped() = runTest(dispatcher) {
        val viewModel = connected {
            it.messages[lobby] = history(lobby, 3).toMutableList()
            it.messages[gaming] = mutableListOf(chatMessage("g1", gaming, "Mira"))
        }
        openChatTab(viewModel)
        viewModel.chat.changeDraft("half a sentence", 15)
        viewModel.chat.startReply(viewModel.chatLocal.messages.first())

        viewModel.connected.join(MOCKUP_GAMING)
        runCurrent()

        assertEquals(gaming, viewModel.chatUi.chat)
        assertEquals("Gaming", viewModel.chatUi.title)
        assertEquals(listOf("g1"), viewModel.chatLocal.messages.map { it.id })
        assertEquals("half a sentence", viewModel.chatUi.draft)
        assertNull("a reply belongs to the chat it was started in", viewModel.chatUi.reply)
        assertEquals(gaming, engine.openChat)
    }

    @Test
    fun aChatThatCannotBeReadSaysSoAndCanBeTriedAgain() = runTest(dispatcher) {
        val viewModel = connected()
        engine.messages[lobby] = history(lobby, 2).toMutableList()
        engine.pageFailure = BridgeException.Io("disk")
        viewModel.connected.join(MOCKUP_GAMING)
        runCurrent()
        assertTrue(viewModel.chatUi.loadFailed)

        engine.pageFailure = null
        viewModel.chat.reload()
        runCurrent()
        assertFalse(viewModel.chatUi.loadFailed)
        assertTrue(viewModel.chatUi.empty)
    }

    // ----- open chat, unread, the badge -----

    @Test
    fun theEngineKnowsTheChatOnlyWhileItsTabIsOnScreenAndTheAppInFront() = runTest(dispatcher) {
        val viewModel = connected()
        assertNull(engine.openChat)

        viewModel.connected.selectTab(ConnectedTab.Chat)
        runCurrent()
        assertNull("not while the app is in the background", engine.openChat)

        viewModel.chat.setResumed(true)
        runCurrent()
        assertEquals(lobby, engine.openChat)

        viewModel.connected.openVoice()
        runCurrent()
        assertNull("the full voice view covers the chat", engine.openChat)
        viewModel.connected.closeVoice()
        runCurrent()
        assertEquals(lobby, engine.openChat)

        viewModel.chat.setResumed(false)
        runCurrent()
        assertNull(engine.openChat)

        viewModel.chat.setResumed(true)
        viewModel.connected.selectTab(ConnectedTab.Channels)
        runCurrent()
        assertNull(engine.openChat)
    }

    @Test
    fun unreadMessagesOfTheCurrentChannelShowOnTheChatTabUntilItIsOpened() = runTest(dispatcher) {
        val viewModel = connected()
        engine.receive(incoming("a"))
        engine.receive(incoming("b"))
        engine.receive(incoming("x", gaming))
        runCurrent()
        assertEquals(2, viewModel.chatBadge.value)
        assertTrue(engine.markReadCalls.isEmpty())

        openChatTab(viewModel)
        assertEquals(0, viewModel.chatBadge.value)
        assertEquals("seen messages are marked read", listOf<ChatId>(lobby), engine.markReadCalls.toList())
        assertEquals(mapOf(gaming to 1u), engine.unread.toMap())
    }

    @Test
    fun unreadCountsFromBeforeTheConnectionAreShown() = runTest(dispatcher) {
        val viewModel = connected { it.unread[lobby] = 5u }
        assertEquals(5, viewModel.chatBadge.value)
    }

    @Test
    fun aMessageArrivingAtTheBottomIsFollowedAndRead() = runTest(dispatcher) {
        val viewModel = connected()
        openChatTab(viewModel)
        val before = viewModel.chatUi.scrollToken

        engine.receive(incoming("a"))
        runCurrent()

        assertEquals(listOf("a"), viewModel.chatLocal.messages.map { it.id })
        assertEquals(before + 1, viewModel.chatUi.scrollToken)
        assertEquals(0, viewModel.chatUi.newMessages)
        assertTrue(engine.unread.isEmpty())
    }

    @Test
    fun aMessageArrivingWhileReadingFurtherUpShowsThePillAndStaysUnread() = runTest(dispatcher) {
        val viewModel = connected { it.messages[lobby] = history(lobby, 30).toMutableList() }
        openChatTab(viewModel)
        viewModel.chat.setAtBottom(false)
        val before = viewModel.chatUi.scrollToken

        engine.receive(incoming("a"))
        runCurrent()
        assertEquals(1, viewModel.chatUi.newMessages)
        assertEquals(before, viewModel.chatUi.scrollToken)
        assertEquals(mapOf(lobby to 1u), engine.unread.toMap())

        viewModel.chat.scrollToNewest()
        runCurrent()
        assertEquals(0, viewModel.chatUi.newMessages)
        assertEquals(before + 1, viewModel.chatUi.scrollToken)
        // The list reports that it arrived at the newest message.
        viewModel.chat.setAtBottom(true)
        runCurrent()
        assertTrue(engine.unread.isEmpty())
    }

    @Test
    fun messagesArrivingWhileTheAppIsInTheBackgroundStayUnread() = runTest(dispatcher) {
        val viewModel = connected()
        openChatTab(viewModel)
        viewModel.chat.setResumed(false)
        runCurrent()

        engine.receive(incoming("a"))
        runCurrent()
        assertEquals(mapOf(lobby to 1u), engine.unread.toMap())
        assertEquals(listOf("a"), viewModel.chatLocal.messages.map { it.id })

        viewModel.chat.setResumed(true)
        runCurrent()
        assertTrue(engine.unread.isEmpty())
    }

    // ----- writing -----

    @Test
    fun typingAnAtSignSuggestsPeopleAndPickingOneCompletesTheName() = runTest(dispatcher) {
        val viewModel = connected {
            it.mentionNames += listOf(MentionCandidate(MOCKUP_ANNA, "Anna"), MentionCandidate(2u, "Ben"), MentionCandidate(null, "channel"))
        }
        viewModel.chat.changeDraft("Hi @", 4)
        runCurrent()
        assertEquals(listOf("Anna", "Ben", "channel"), viewModel.chatUi.mentions.map { it.name })

        viewModel.chat.changeDraft("Hi @an", 6)
        runCurrent()
        assertEquals(listOf("Anna", "channel"), viewModel.chatUi.mentions.map { it.name })

        val revision = viewModel.chatUi.draftRevision
        viewModel.chat.pickMention(viewModel.chatUi.mentions.first())
        runCurrent()
        assertEquals("Hi @Anna ", viewModel.chatUi.draft)
        assertEquals(9, viewModel.chatUi.cursor)
        assertEquals("the field takes the completed text over", revision + 1, viewModel.chatUi.draftRevision)
        assertTrue(viewModel.chatUi.mentions.isEmpty())

        viewModel.chat.changeDraft("Hi @Anna x", 10)
        runCurrent()
        assertTrue("no list outside a mention", viewModel.chatUi.mentions.isEmpty())
    }

    @Test
    fun sendingClearsTheFieldAndAppendsTheOwnMessage() = runTest(dispatcher) {
        val viewModel = connected()
        openChatTab(viewModel)
        viewModel.chat.changeDraft("  Hello there  ", 15)
        runCurrent()
        assertTrue(viewModel.chatUi.canSend)
        val before = viewModel.chatUi.scrollToken

        viewModel.chat.send()
        assertEquals("the field is empty at once", "", viewModel.chatLocal.draft)
        assertEquals(1, viewModel.chatLocal.pending.size)
        runCurrent()

        assertTrue(viewModel.chatLocal.pending.isEmpty())
        val sent = viewModel.chatLocal.messages.single()
        assertTrue(sent.own)
        assertEquals("Hello there", sent.content.plainText())
        assertTrue(viewModel.chatUi.scrollToken > before)
    }

    @Test
    fun nothingIsSentWhileTheFieldIsEmptyOrTheTextTooLong() = runTest(dispatcher) {
        val viewModel = connected { it.limits = ChatLimits(text = 10u, image = 0u, allowHtml = true) }
        viewModel.chat.send()
        viewModel.chat.changeDraft("   ", 3)
        viewModel.chat.send()
        viewModel.chat.changeDraft("12345678901", 11)
        runCurrent()
        assertEquals(-1, viewModel.chatUi.charactersLeft)
        assertFalse(viewModel.chatUi.canSend)
        viewModel.chat.send()
        runCurrent()
        assertTrue(engine.messages[lobby].isNullOrEmpty())
        assertEquals("the text stays in the field", "12345678901", viewModel.chatUi.draft)
    }

    @Test
    fun aReplyCarriesTheQuoteOfTheMessageAndCanBeCancelled() = runTest(dispatcher) {
        val original = incoming("a").copy(quote = ReplyQuote("Anna", "can you host?"))
        val viewModel = connected { it.messages[lobby] = mutableListOf(original) }

        viewModel.chat.startReply(original)
        runCurrent()
        assertEquals(ReplyTarget("a", ReplyQuote("Anna", "can you host?")), viewModel.chatUi.reply)
        viewModel.chat.cancelReply()
        runCurrent()
        assertNull(viewModel.chatUi.reply)

        viewModel.chat.startReply(original)
        viewModel.chat.changeDraft("Sure", 4)
        viewModel.chat.send()
        runCurrent()
        assertNull(viewModel.chatUi.reply)
        assertEquals(ReplyQuote("Anna", "can you host?"), viewModel.chatLocal.messages.last().content.reply)
    }

    @Test
    fun aMessageThatDidNotGetOutKeepsItsTextAndCanBeRetried() = runTest(dispatcher) {
        val viewModel = connected()
        engine.sendFailure = BridgeException.NotConnected("gone")
        viewModel.chat.changeDraft("Important", 9)
        viewModel.chat.send()
        runCurrent()

        val failed = viewModel.chatLocal.pending.single()
        assertEquals(SendFailure.NotSent, failed.failure)
        assertEquals(PendingContent.Text("Important", null), failed.content)
        assertTrue(viewModel.chatUi.rows.any { it is ChatRow.Pending })

        viewModel.chat.retry(failed.id)
        runCurrent()
        assertEquals("still failing: still there", SendFailure.NotSent, viewModel.chatLocal.pending.single().failure)

        engine.sendFailure = null
        viewModel.chat.retry(failed.id)
        runCurrent()
        assertTrue(viewModel.chatLocal.pending.isEmpty())
        assertEquals("Important", viewModel.chatLocal.messages.single().content.plainText())
    }

    @Test
    fun aFailedMessageCanBeDiscarded() = runTest(dispatcher) {
        val viewModel = connected()
        engine.sendFailure = BridgeException.Io("x")
        viewModel.chat.changeDraft("Never mind", 10)
        viewModel.chat.send()
        runCurrent()
        viewModel.chat.discard(viewModel.chatLocal.pending.single().id)
        runCurrent()
        assertTrue(viewModel.chatLocal.pending.isEmpty())
        assertTrue(viewModel.chatUi.empty)
    }

    @Test
    fun aPictureIsSentAndARefusedOneSaysSoPlainly() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.chat.openImageSources()
        runCurrent()
        assertEquals(ChatSheet.ImageSource(files = true), viewModel.chatUi.sheet)

        viewModel.chat.sendImage(byteArrayOf(1, 2, 3), "image/png")
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertTrue(viewModel.chatLocal.messages.single().own)

        engine.sendFailure = BridgeException.InvalidInput("too large")
        viewModel.chat.sendImage(ByteArray(10), "image/jpeg")
        runCurrent()
        assertEquals("the size rules refuse it; trying again cannot work", SendFailure.Refused, viewModel.chatLocal.pending.single().failure)

        viewModel.chat.imageUnreadable()
        runCurrent()
        assertEquals(ChatNotice.ImageUnreadable, viewModel.chatUi.notice)
        viewModel.chat.dismissNotice()
        runCurrent()
        assertNull(viewModel.chatUi.notice)
    }

    // ----- GIF favourites -----

    @Test
    fun gifFavouritesAreListedSentRemovedAndAdded() = runTest(dispatcher) {
        val viewModel = connected {
            it.gifFavourites += GifFavourite("https://gifs.example/a.gif", 0, 0)
            it.gifFavourites += GifFavourite("https://gifs.example/b.gif", 0, 0)
        }
        viewModel.chat.openGifs()
        runCurrent()
        assertEquals(
            listOf("https://gifs.example/a.gif", "https://gifs.example/b.gif"),
            (viewModel.chatUi.sheet as ChatSheet.Gifs).favourites.map { it.url },
        )

        viewModel.chat.removeGif("https://gifs.example/a.gif")
        runCurrent()
        assertEquals(listOf("https://gifs.example/b.gif"), (viewModel.chatUi.sheet as ChatSheet.Gifs).favourites.map { it.url })
        assertEquals(listOf("https://gifs.example/b.gif"), engine.gifFavourites.map { it.url })

        viewModel.chat.sendGif("https://gifs.example/b.gif")
        runCurrent()
        assertNull("the sheet closes when a GIF is picked", viewModel.chatUi.sheet)
        assertEquals("https://gifs.example/b.gif", viewModel.chatLocal.messages.single().content.plainText())

        viewModel.chat.addGif("https://gifs.example/c.gif")
        runCurrent()
        assertEquals(ChatNotice.GifSaved, viewModel.chatUi.notice)
        assertTrue(engine.gifFavourites.any { it.url == "https://gifs.example/c.gif" })
    }

    // ----- links and pictures -----

    @Test
    fun anOrdinaryLinkGoesStraightToTheBrowser() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.chat.tapLink(SafeLink("https://nordlicht.example/rules", "nordlicht.example", LinkKind.WEB, misleading = false))
        runCurrent()
        assertEquals("https://nordlicht.example/rules", viewModel.chatUi.urlToOpen)
        assertNull(viewModel.chatUi.sheet)
        viewModel.chat.urlOpened()
        runCurrent()
        assertNull(viewModel.chatUi.urlToOpen)
    }

    @Test
    fun aMisleadingLinkShowsItsRealTargetAndOpensOnlyAfterConfirming() = runTest(dispatcher) {
        val viewModel = connected()
        val link = SafeLink("https://bank.example.evil.test/login", "bank.example.evil.test", LinkKind.WEB, misleading = true)

        viewModel.chat.tapLink(link)
        runCurrent()
        assertEquals(ChatSheet.LinkWarning(link), viewModel.chatUi.sheet)
        assertNull("nothing is opened before the user decides", viewModel.chatUi.urlToOpen)

        viewModel.chat.dismissSheet()
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertNull(viewModel.chatUi.urlToOpen)

        viewModel.chat.tapLink(link)
        viewModel.chat.confirmLink()
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertEquals("https://bank.example.evil.test/login", viewModel.chatUi.urlToOpen)
    }

    @Test
    fun aPictureOpensInTheViewerAndCloses() = runTest(dispatcher) {
        val viewModel = connected()
        val source = ChatImageSource.Embedded(lobby, "m1", "i1", 10, 10)
        viewModel.chat.openViewer(source)
        runCurrent()
        assertEquals(source, viewModel.chatUi.viewer)
        viewModel.chat.closeViewer()
        runCurrent()
        assertNull(viewModel.chatUi.viewer)
    }

    @Test
    fun disconnectingClosesTheChat() = runTest(dispatcher) {
        val viewModel = connected { it.unread[lobby] = 2u }
        openChatTab(viewModel)
        viewModel.disconnect()
        runCurrent()
        assertNull(viewModel.chatState.value)
        assertNull(viewModel.chatLocal.chat)
        assertNull(engine.openChat)
        assertEquals(0, viewModel.chatBadge.value)
    }

    // ----- editing and deleting own messages -----

    /** An own message that was just sent, and the view model that shows it. */
    private fun TestScope.withOwnMessage(text: String = "the crahs", configure: (FakeEngine) -> Unit = {}): Pair<AppViewModel, ChatMessage> {
        val viewModel = connected {
            it.ownSentAtMs = System.currentTimeMillis()
            configure(it)
        }
        openChatTab(viewModel)
        viewModel.chat.changeDraft(text, text.length)
        viewModel.chat.send()
        runCurrent()
        return viewModel to viewModel.chatLocal.messages.single()
    }

    private fun AppViewModel.shown(id: String) = chatLocal.messages.first { it.id == id }

    @Test
    fun theActionsOfAnOwnMessageOfferEditAndDeleteThoseOfOthersOnlyReply() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        viewModel.chat.openActions(own)
        runCurrent()
        val sheet = viewModel.chatUi.sheet as ChatSheet.MessageActions
        assertEquals(own.id, sheet.message.id)
        assertEquals(EditAction.Offered, sheet.edit)
        assertTrue(sheet.message.canDelete())

        engine.receive(incoming("theirs"))
        runCurrent()
        viewModel.chat.openActions(viewModel.shown("theirs"))
        runCurrent()
        val theirs = viewModel.chatUi.sheet as ChatSheet.MessageActions
        assertEquals(EditAction.Hidden, theirs.edit)
        assertFalse(theirs.message.canDelete())
        // Reply is on the sheet of every message.
        viewModel.chat.startReply(theirs.message)
        runCurrent()
        assertNull("the sheet closes", viewModel.chatUi.sheet)
        assertEquals("theirs", viewModel.chatUi.reply?.messageId)
    }

    @Test
    fun editLoadsTheTextIntoTheFieldAndSaveShowsTheMessageAsEdited() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        viewModel.chat.changeDraft("typed before", 12)
        viewModel.chat.startReply(own)
        viewModel.chat.openActions(own)
        viewModel.chat.startEdit(own.id)
        runCurrent()
        assertEquals("the crahs", viewModel.chatUi.draft)
        assertEquals(own.id, viewModel.chatUi.edit?.messageId)
        assertNull("replying and editing exclude each other", viewModel.chatUi.reply)
        assertNull("the sheet closes", viewModel.chatUi.sheet)
        assertTrue(viewModel.chatUi.rows.filterIsInstance<ChatRow.Message>().single().editing)

        viewModel.chat.changeDraft("the crash", 9)
        viewModel.chat.send()
        runCurrent()
        val edited = viewModel.shown(own.id)
        assertEquals("the crash", edited.content.plainText())
        assertEquals(engine.editedAtMs, edited.editedAtMs)
        assertEquals("one message, not a new one", 1, engine.messages[lobby]?.size)
        assertNull(viewModel.chatUi.edit)
        assertEquals("what was typed before comes back", "typed before", viewModel.chatUi.draft)
        assertEquals(ChatAnnouncement.Edited, viewModel.chatUi.announcement)
    }

    @Test
    fun cancelAndUnchangedTextEndEditingWithoutChangingTheMessage() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("something else", 14)
        viewModel.chat.cancelEdit()
        runCurrent()
        assertNull(viewModel.chatUi.edit)
        assertEquals("", viewModel.chatUi.draft)

        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("the crahs  ", 11)
        viewModel.chat.send()
        runCurrent()
        assertNull(viewModel.chatUi.edit)
        assertNull("no marker", viewModel.shown(own.id).editedAtMs)
        assertNull("no word about it", viewModel.chatUi.announcement)
    }

    @Test
    fun savingNoTextAsksAboutDeletingAndNoGoesBackToEditing() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("", 0)
        runCurrent()
        assertTrue("no text can be saved: it asks", viewModel.chatUi.canSend)
        viewModel.chat.send()
        runCurrent()
        assertEquals(own.id, (viewModel.chatUi.sheet as ChatSheet.DeleteMessage).message.id)
        viewModel.chat.cancelDelete()
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertEquals("editing goes on", own.id, viewModel.chatUi.edit?.messageId)
        assertFalse(viewModel.shown(own.id).deleted)

        viewModel.chat.send()
        runCurrent()
        viewModel.chat.confirmDelete()
        runCurrent()
        assertTrue(viewModel.shown(own.id).deleted)
        assertNull("editing ended with the message", viewModel.chatUi.edit)
    }

    @Test
    fun deleteAsksFirstAndLeavesThePlaceholderInPlaceOfTheMessage() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        viewModel.chat.openActions(own)
        viewModel.chat.askDelete(own.id)
        runCurrent()
        assertEquals(own.id, (viewModel.chatUi.sheet as ChatSheet.DeleteMessage).message.id)
        assertFalse("nothing happens before the answer", engine.messages[lobby]!!.single().deleted)

        viewModel.chat.confirmDelete()
        runCurrent()
        val placeholder = viewModel.shown(own.id)
        assertTrue(placeholder.deleted)
        assertEquals("", placeholder.content.plainText())
        assertNull(viewModel.chatUi.sheet)
        assertEquals(ChatAnnouncement.Deleted, viewModel.chatUi.announcement)
        // The placeholder offers nothing.
        viewModel.chat.openActions(placeholder)
        viewModel.chat.startReply(placeholder)
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertNull(viewModel.chatUi.reply)
    }

    @Test
    fun editIsNoLongerOfferedOnceTheTimeForEditingIsOver() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage { it.ownSentAtMs = System.currentTimeMillis() - 25 * 60 * 60 * 1000L }
        viewModel.chat.openActions(own)
        runCurrent()
        val sheet = viewModel.chatUi.sheet as ChatSheet.MessageActions
        assertEquals(EditAction.Hidden, sheet.edit)
        assertTrue("deleting has no time limit", sheet.message.canDelete())
        viewModel.chat.startEdit(own.id)
        runCurrent()
        assertNull(viewModel.chatUi.edit)
    }

    @Test
    fun aMessageChangedBySomebodyElseIsReplacedAndNeverCountsAsNew() = runTest(dispatcher) {
        val viewModel = connected()
        openChatTab(viewModel)
        engine.receive(incoming("a1"))
        runCurrent()
        viewModel.chat.setAtBottom(false)
        val scroll = viewModel.chatUi.scrollToken

        engine.changed(incoming("a1").copy(content = app.mumcord.mobile.session.messageContent("fixed"), editedAtMs = 5))
        runCurrent()
        assertEquals("fixed", viewModel.shown("a1").content.plainText())
        assertEquals(5L, viewModel.shown("a1").editedAtMs)
        assertEquals(1, viewModel.chatLocal.messages.size)
        assertEquals(0, viewModel.chatUi.newMessages)
        assertEquals(scroll, viewModel.chatUi.scrollToken)

        // Deleted while the user was answering it: nothing of its text stays in the reply bar.
        viewModel.chat.startReply(viewModel.shown("a1"))
        runCurrent()
        engine.changed(incoming("a1").copy(deleted = true))
        runCurrent()
        assertTrue(viewModel.shown("a1").deleted)
        assertNull(viewModel.chatUi.reply)
    }

    @Test
    fun anEditThatFailsKeepsTheTextInTheFieldAndSaysSo() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage()
        engine.changeFailure = BridgeException.Internal("no")
        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("the crash", 9)
        viewModel.chat.send()
        runCurrent()
        assertEquals(ChatNotice.ChangeFailed, viewModel.chatUi.notice)
        assertEquals("the crash", viewModel.chatUi.draft)
        assertEquals(own.id, viewModel.chatUi.edit?.messageId)
        assertTrue("it can be saved again", viewModel.chatUi.canSend)

        viewModel.chat.cancelEdit()
        viewModel.chat.askDelete(own.id)
        viewModel.chat.confirmDelete()
        runCurrent()
        assertEquals(ChatNotice.DeleteFailed, viewModel.chatUi.notice)
        assertFalse(viewModel.shown(own.id).deleted)
        assertNull(viewModel.chatUi.sheet)
    }

    @Test
    fun aChangeThatWasNotSentCanBeTriedAgainOrDiscarded() = runTest(dispatcher) {
        val (viewModel, own) = withOwnMessage { it.changesWait = true }
        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("the crash", 9)
        viewModel.chat.send()
        runCurrent()
        val waiting = viewModel.shown(own.id)
        assertEquals("the new text shows at once", "the crash", waiting.content.plainText())
        assertEquals(PendingChangeKind.EDIT, waiting.pendingChange?.kind)
        assertNull("not edited for other people yet", waiting.editedAtMs)
        assertEquals(ChatAnnouncement.EditNotSent, viewModel.chatUi.announcement)

        // Still no connection: trying again says so and the change keeps waiting.
        viewModel.chat.retryChange(own.id)
        runCurrent()
        assertEquals(ChatNotice.ChangeFailed, viewModel.chatUi.notice)
        assertEquals(PendingChangeKind.EDIT, viewModel.shown(own.id).pendingChange?.kind)

        viewModel.chat.discardChange(own.id)
        runCurrent()
        assertEquals("the original again", "the crahs", viewModel.shown(own.id).content.plainText())
        assertNull(viewModel.shown(own.id).pendingChange)

        viewModel.chat.startEdit(own.id)
        viewModel.chat.changeDraft("the crash", 9)
        viewModel.chat.send()
        runCurrent()
        engine.changesWait = false
        viewModel.chat.retryChange(own.id)
        runCurrent()
        assertNull(viewModel.shown(own.id).pendingChange)
        assertEquals(engine.editedAtMs, viewModel.shown(own.id).editedAtMs)
    }

    @Test
    fun hidingAPreviewCardTakesItAwayAtOnceAndTellsTheEngine() = runTest(dispatcher) {
        val viewModel = connected { it.messages[lobby] = mutableListOf(incoming("p1")) }
        openChatTab(viewModel)
        viewModel.chat.dismissPreview(viewModel.shown("p1"), "https://example.org/")
        assertEquals(listOf("https://example.org/"), viewModel.shown("p1").dismissedPreviews)
        runCurrent()
        assertEquals(listOf("p1" to "https://example.org/"), engine.dismissedPreviews.toList())
    }

    // ----- reactions -----

    private fun TestScope.withIncoming(reactions: List<app.mumcord.mobile.bridge.Reaction> = emptyList()): AppViewModel {
        val viewModel = connected {
            it.messages[lobby] = mutableListOf(
                chatMessage("r1", lobby, "Anna", MOCKUP_ANNA, sentAtMs = 1_000, reactions = reactions),
            )
        }
        openChatTab(viewModel)
        return viewModel
    }

    @Test
    fun theQuickRowReactsAndATapOnTheChipTakesItBack() = runTest(dispatcher) {
        val viewModel = withIncoming()
        viewModel.chat.openActions(viewModel.shown("r1"))
        runCurrent()
        val sheet = viewModel.chatUi.sheet as ChatSheet.MessageActions
        assertEquals(listOf("👍", "❤️", "😂", "😮", "😢", "🎉"), sheet.quick.map { it.emoji })
        assertEquals("thumbs up", sheet.quick[0].name)

        viewModel.chat.react("r1", "👍")
        runCurrent()
        assertNull("the sheet closes", viewModel.chatUi.sheet)
        val row = (viewModel.chatUi.rows.last() as ChatRow.Message).reactions!!
        assertEquals(listOf(ReactionChip("👍", 1, own = true, name = "thumbs up")), row.chips)
        assertEquals(ChatAnnouncement.ReactionAdded, viewModel.chatUi.announcement)

        viewModel.chat.react("r1", "👍")
        runCurrent()
        assertEquals(listOf(Triple("r1", "👍", true), Triple("r1", "👍", false)), engine.reactCalls.toList())
        assertNull((viewModel.chatUi.rows.last() as ChatRow.Message).reactions)
        assertEquals(ChatAnnouncement.ReactionRemoved, viewModel.chatUi.announcement)
    }

    @Test
    fun reactionsOfOthersArriveAndAreNamedForScreenReaders() = runTest(dispatcher) {
        val viewModel = withIncoming()
        engine.emit(BridgeEvent.ChatReactionsChanged("r1", listOf(reaction("🎉", count = 3))))
        runCurrent()
        val chip = (viewModel.chatUi.rows.last() as ChatRow.Message).reactions!!.chips.single()
        assertEquals(ReactionChip("🎉", 3, own = false, name = "party popper"), chip)

        viewModel.chat.openReactions("r1")
        runCurrent()
        val sheet = viewModel.chatUi.sheet as ChatSheet.Reactions
        assertEquals(listOf("Person 1", "Person 2", "Person 3"), sheet.message.reactions.single().reactors.map { it.name })
    }

    @Test
    fun overTheLimitsTheAppSaysWhyInsteadOfReacting() = runTest(dispatcher) {
        val twenty = FAKE_EMOJI.take(16).map { reaction(it.emoji) } + listOf("🔥", "⭐", "🌙", "🌈").map { reaction(it) }
        val viewModel = withIncoming(twenty)
        viewModel.chat.react("r1", "🦊")
        runCurrent()
        assertEquals(ChatNotice.ReactionMessageFull, viewModel.chatUi.notice)
        assertTrue(engine.reactCalls.isEmpty())
        // An existing chip can still be added to.
        viewModel.chat.react("r1", "👍")
        runCurrent()
        assertEquals(1, engine.reactCalls.size)
    }

    @Test
    fun tenOwnReactionsAreTheMostOnOneMessage() {
        val own = FAKE_EMOJI.take(10).map { reaction(it.emoji, own = true) }
        assertEquals(ReactionBlock.PersonFull, reactionBlock(own, "🐶"))
        assertNull("taking one back is always possible", reactionBlock(own, "👍"))
        assertNull(reactionBlock(own.take(9), "🐶"))
    }

    @Test
    fun thePickerSearchesAndReactsWithTheSkinTone() = runTest(dispatcher) {
        val viewModel = withIncoming()
        engine.appSettings = engine.appSettings.copy(emojiSkinTone = 3u)
        viewModel.chat.setSkinTone(3)
        runCurrent()
        viewModel.chat.openPicker("r1")
        runCurrent()
        val picker = viewModel.chatUi.sheet as ChatSheet.EmojiPicker
        assertEquals(3, picker.tone)
        assertTrue(picker.catalog!!.sections.isNotEmpty())
        assertEquals("👍🏽", picker.catalog!!.sections.flatMap { it.emoji }.first { it.emoji == "👍" }.toned(picker.tone))

        viewModel.chat.searchEmoji("pizza")
        runCurrent()
        assertEquals(listOf("🍕"), (viewModel.chatUi.sheet as ChatSheet.EmojiPicker).results!!.map { it.emoji })
        viewModel.chat.searchEmoji("")
        runCurrent()
        assertNull((viewModel.chatUi.sheet as ChatSheet.EmojiPicker).results)

        viewModel.chat.react("r1", "👍🏽")
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertEquals(Triple("r1", "👍🏽", true), engine.reactCalls.single())
    }

    @Test
    fun moreThanTenChipsFoldBehindACount() = runTest(dispatcher) {
        val viewModel = withIncoming(FAKE_EMOJI.take(13).map { reaction(it.emoji) })
        val folded = (viewModel.chatUi.rows.last() as ChatRow.Message).reactions!!
        assertEquals(10, folded.chips.size)
        assertEquals(3, folded.hidden)
        viewModel.chat.toggleChips("r1")
        runCurrent()
        assertEquals(13, (viewModel.chatUi.rows.last() as ChatRow.Message).reactions!!.chips.size)
    }

    @Test
    fun withoutAConnectionTheChipsOnlyShow() = runTest(dispatcher) {
        val viewModel = withIncoming(listOf(reaction("👍")))
        engine.emit(BridgeEvent.ConnectionChanged(ConnectionState.Reconnecting(1u, 5u, 2u)))
        runCurrent()
        val row = viewModel.chatUi.rows.filterIsInstance<ChatRow.Message>().last().reactions!!
        assertFalse(row.canChange)
        viewModel.chat.openActions(viewModel.shown("r1"))
        runCurrent()
        assertTrue((viewModel.chatUi.sheet as ChatSheet.MessageActions).quick.isEmpty())
    }
}
