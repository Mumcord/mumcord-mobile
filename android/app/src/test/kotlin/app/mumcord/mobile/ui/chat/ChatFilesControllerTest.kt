// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileDownloadBlock
import app.mumcord.mobile.bridge.FileSharingUnavailable
import app.mumcord.mobile.bridge.OwnShare
import app.mumcord.mobile.session.FakeEngine
import app.mumcord.mobile.session.MOCKUP_ANNA
import app.mumcord.mobile.session.MOCKUP_LOBBY
import app.mumcord.mobile.session.SessionRepository
import app.mumcord.mobile.session.chatMessage
import app.mumcord.mobile.session.fileCard
import app.mumcord.mobile.session.mockupServer
import app.mumcord.mobile.session.savedServer
import app.mumcord.mobile.ui.AppViewModel
import app.mumcord.mobile.ui.connect.FakeLocalNetworkGateway
import app.mumcord.mobile.ui.connected.ConnectedTab
import app.mumcord.mobile.ui.connected.FakeMicrophoneAccess
import app.mumcord.mobile.ui.setup.SetupStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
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

/** File sharing in the channel chat (FR-5.110 … FR-5.114) through the view model, against the fake engine. */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatFilesControllerTest {
    private val dispatcher = StandardTestDispatcher()
    private lateinit var engine: FakeEngine
    private val lobby = ChatId.Channel(MOCKUP_LOBBY)
    private val copied = mutableListOf<Pair<String, String>>()
    private var copyWorks = true
    private val mobileData = MutableStateFlow(false)

    private object DoneSetup : SetupStore {
        override val firstStartDone = true
        override fun markFirstStartDone() = Unit
    }

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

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
        val copier = FileCopier { source, target ->
            copied += source to target
            copyWorks
        }
        return AppViewModel(
            repository,
            DoneSetup,
            FakeLocalNetworkGateway(),
            FakeMicrophoneAccess(),
            fileCopier = copier,
            onMobileData = mobileData,
        ).also { viewModel ->
            backgroundScope.launch { viewModel.uiState.collect() }
            backgroundScope.launch { viewModel.chatState.collect() }
            runCurrent()
            viewModel.connect(1)
            runCurrent()
            viewModel.connected.selectTab(ConnectedTab.Chat)
            viewModel.chat.setResumed(true)
            runCurrent()
        }
    }

    private val AppViewModel.chatUi get() = chatState.value!!
    private val AppViewModel.chatLocal get() = chat.local.value

    private fun offer(card: app.mumcord.mobile.bridge.FileCard = fileCard()) =
        chatMessage("offer", lobby, "Anna", MOCKUP_ANNA, sentAtMs = 1_000_000, file = card)

    // ----- the attach menu -----

    @Test
    fun theAttachMenuOffersFilesWithTheServersReasonWhenTheyCannotBeShared() = runTest(dispatcher) {
        val viewModel = connected { it.filesUnavailable = FileSharingUnavailable.NO_RELAY }
        mobileData.value = true
        viewModel.chat.openImageSources()
        runCurrent()
        assertEquals(
            ChatSheet.ImageSource(files = true, filesUnavailable = FileSharingUnavailable.NO_RELAY, onMobileData = true),
            viewModel.chatUi.sheet,
        )
    }

    // ----- sharing -----

    @Test
    fun pickedFilesAreCopiedAndBecomeChipsAndATooLargeOneIsRefusedAtOnce() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.chat.filesPicked(
            listOf(
                PickedFile("content://video", "clip.mp4", 5_000_000),
                PickedFile("content://huge", "huge.iso", MAX_SHARED_FILE_BYTES + 1),
            ),
        )
        runCurrent()
        assertEquals("only the file that may be shared is copied", listOf("content://video"), copied.map { it.first })
        val (clip, huge) = viewModel.chatUi.attached
        assertTrue(clip.ready)
        assertEquals(AttachPhase.TooLarge, huge.phase)
        assertTrue("a ready file can be sent without text", viewModel.chatUi.canSend)

        viewModel.chat.removeAttached(huge.key)
        runCurrent()
        assertEquals(listOf(clip.key), viewModel.chatUi.attached.map { it.key })
    }

    @Test
    fun aFileThatCannotBeReadSaysSoAndMoreThanTenAreRefused() = runTest(dispatcher) {
        val viewModel = connected()
        copyWorks = false
        viewModel.chat.filesPicked(listOf(PickedFile("content://gone", "gone.pdf", 10)))
        runCurrent()
        assertEquals(AttachPhase.Unreadable, viewModel.chatUi.attached.single().phase)
        assertFalse(viewModel.chatUi.canSend)

        copyWorks = true
        viewModel.chat.filesPicked((1..12).map { PickedFile("content://$it", "$it.txt", 1) })
        runCurrent()
        assertEquals(MAX_ATTACHED_FILES, viewModel.chatUi.attached.size)
        assertEquals(ChatNotice.TooManyFiles, viewModel.chatUi.notice)
    }

    @Test
    fun sendingPostsOneOfferPerFileAndTheChipsLeave() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.chat.filesPicked(listOf(PickedFile("content://a", "a.mp4", 10), PickedFile("content://b", "b.pdf", 10)))
        runCurrent()
        viewModel.chat.send()
        runCurrent()
        assertTrue(viewModel.chatUi.attached.isEmpty())
        val cards = viewModel.chatLocal.messages.mapNotNull { it.file }
        assertEquals(listOf("a.mp4", "b.pdf"), cards.map { it.name })
        assertTrue(cards.all { it.own })
        assertTrue("no text message was sent", viewModel.chatLocal.pending.isEmpty())
    }

    @Test
    fun removingAChipDeletesItsCopy() = runTest(dispatcher) {
        val viewModel = connected()
        viewModel.chat.filesPicked(listOf(PickedFile("content://a", "a.mp4", 10)))
        runCurrent()
        val chipId = viewModel.chatUi.attached.single().chipId!!
        viewModel.chat.removeAttached(viewModel.chatUi.attached.single().key)
        runCurrent()
        assertEquals("its copy is deleted with the chip", listOf(chipId), engine.removedChips)
    }

    @Test
    fun anOwnCardStopsSharing() = runTest(dispatcher) {
        val viewModel = connected()
        val own = fileCard(own = true, share = OwnShare(true, null, listOf("Ben"), null, 0u, 0u))
        engine.receive(offer(own))
        runCurrent()
        viewModel.chat.stopSharing(own.shareId)
        runCurrent()
        assertEquals(listOf(own.shareId), engine.stoppedShares)
    }

    // ----- receiving -----

    @Test
    fun aDownloadStartsOnlyAfterTheConfirmation() = runTest(dispatcher) {
        val viewModel = connected()
        engine.receive(offer())
        runCurrent()
        val card = viewModel.chatLocal.messages.single().file!!
        mobileData.value = true
        runCurrent()

        viewModel.chat.askDownload(card.shareId)
        runCurrent()
        assertEquals(ChatSheet.DownloadFile(card, onMobileData = true), viewModel.chatUi.sheet)
        assertTrue("nothing is loaded before the confirmation", engine.downloads.isEmpty())

        viewModel.chat.cancelDownloadAsk()
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
        assertTrue(engine.downloads.isEmpty())

        viewModel.chat.askDownload(card.shareId)
        viewModel.chat.confirmDownload()
        runCurrent()
        assertEquals(listOf(card.shareId), engine.downloads)

        engine.emit(BridgeEvent.FileCardChanged(card.copy(state = FileCardState.Downloading(10u, 5u))))
        runCurrent()
        assertTrue(viewModel.chatLocal.messages.single().file!!.downloading())
        viewModel.chat.cancelDownload(card.shareId)
        runCurrent()
        assertEquals(listOf(card.shareId), engine.cancelledDownloads)
    }

    @Test
    fun aCardThatCannotBeDownloadedOpensNoConfirmation() = runTest(dispatcher) {
        val viewModel = connected()
        val blocked = fileCard(downloadBlock = FileDownloadBlock.Unavailable(FileSharingUnavailable.NO_RELAY))
        engine.receive(offer(blocked))
        runCurrent()
        viewModel.chat.askDownload(blocked.shareId)
        runCurrent()
        assertNull(viewModel.chatUi.sheet)
    }

    @Test
    fun aCheckedFileIsHandedToTheSystemAndAProgramAsksOnceMore() = runTest(dispatcher) {
        val viewModel = connected()
        val done = fileCard(state = FileCardState.Done)
        val program = fileCard(shareId = "program", name = "setup.exe", risky = true, state = FileCardState.Done)
        engine.receive(offer(done))
        engine.receive(chatMessage("program", lobby, "Anna", MOCKUP_ANNA, sentAtMs = 1_000_001, file = program))
        engine.downloadedPaths[done.shareId] = "/data/engine/downloads/Mumcord/holiday-clip.mp4"
        engine.downloadedPaths[program.shareId] = "/data/engine/downloads/Mumcord/setup.exe"
        runCurrent()

        viewModel.chat.handOver(done, FileRequestKind.Save)
        runCurrent()
        assertEquals(FileRequestKind.Save, viewModel.chatUi.fileRequest?.kind)
        viewModel.chat.fileRequestDone(ChatNotice.FileSaved)
        runCurrent()
        assertNull(viewModel.chatUi.fileRequest)
        assertEquals(ChatNotice.FileSaved, viewModel.chatUi.notice)

        viewModel.chat.handOver(program, FileRequestKind.Open)
        runCurrent()
        assertEquals(ChatSheet.OpenRiskyFile(program), viewModel.chatUi.sheet)
        assertNull(viewModel.chatUi.fileRequest)
        viewModel.chat.confirmOpen()
        runCurrent()
        assertEquals(FileRequest(FileRequestKind.Open, "/data/engine/downloads/Mumcord/setup.exe", "setup.exe", "video/mp4"), viewModel.chatUi.fileRequest)

        engine.downloadedPaths.clear()
        viewModel.chat.fileRequestDone()
        viewModel.chat.handOver(done, FileRequestKind.Open)
        runCurrent()
        assertEquals(ChatNotice.FileGone, viewModel.chatUi.notice)
    }
}
