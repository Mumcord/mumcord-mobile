// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileChip
import app.mumcord.mobile.bridge.FileChipState
import app.mumcord.mobile.bridge.FileDownloadBlock
import app.mumcord.mobile.session.chatMessage
import app.mumcord.mobile.session.fileCard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The pure rules of the file cards and the chosen files. */
class ChatFilesTest {
    private val chat = ChatId.Channel(1u)

    @Test
    fun aChangedCardReplacesTheOneOfItsMessage() {
        val card = fileCard()
        val local = ChatLocal(chat = chat, messages = listOf(chatMessage("1", chat, file = card), chatMessage("2", chat)))
        val changed = local.fileCardChanged(card.copy(state = FileCardState.Checking))
        assertEquals(FileCardState.Checking, changed.messages.first().file?.state)
        assertEquals(local.messages[1], changed.messages[1])
        assertEquals("a card of another chat changes nothing", local, local.fileCardChanged(fileCard(shareId = "other")))
    }

    @Test
    fun aSentChipLeavesTheFieldAndAFailedOneStays() {
        val chip = FileChip(7u, "a.mp4", 10u, FileChipState.Ready)
        val local = ChatLocal(chat = chat, attached = listOf(AttachedFile(1, "a.mp4", 10, AttachPhase.Chip(chip))))
        val checking = local.fileChipChanged(chip.copy(state = FileChipState.Checking(1u, 2u)))
        assertFalse(checking.attached.single().ready)
        assertTrue(local.fileChipChanged(chip.copy(state = FileChipState.Sent)).attached.isEmpty())
    }

    @Test
    fun downloadIsOfferedOnlyWithoutABlock() {
        assertTrue(fileCard().canDownload())
        assertTrue(fileCard(state = FileCardState.Cancelled).canDownload())
        assertFalse(fileCard(own = true).canDownload())
        assertFalse(fileCard(downloadBlock = FileDownloadBlock.AnotherDownload).canDownload())
        assertFalse(fileCard(state = FileCardState.Done).canDownload())
        assertTrue(fileCard(state = FileCardState.Queued(2u)).downloading())
    }

    @Test
    fun theTypeAndTheShortChecksumAreWrittenAsOnTheDesktop() {
        assertEquals("FIG", fileTypeLabel("design-v3.fig"))
        assertEquals("", fileTypeLabel("README"))
        assertEquals("3f9a…c21e", shortChecksum("3f9a" + "0".repeat(56) + "c21e"))
    }

    @Test
    fun pickedFilesStopAtTenAndTooLargeOnesAreNotCopied() {
        val files = (1..11).map { PickedFile("s$it", "$it.bin", if (it == 1) MAX_SHARED_FILE_BYTES + 1 else 1) }
        val (state, toCopy, tooMany) = ChatLocal(chat = chat).filesPicked(files, firstKey = 100)
        assertEquals(MAX_ATTACHED_FILES, state.attached.size)
        assertEquals(AttachPhase.TooLarge, state.attached.first().phase)
        assertEquals(MAX_ATTACHED_FILES - 1, toCopy.size)
        assertTrue(tooMany)
    }
}
