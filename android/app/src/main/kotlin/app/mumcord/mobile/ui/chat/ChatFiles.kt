// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.FileCard
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileChip
import app.mumcord.mobile.bridge.FileChipState

/**
 * File sharing in the channel chat (FR-5.110 … FR-5.114): the files chosen for the message field
 * and what the cards of shared files ask the system to do. The rules are the engine's; this is
 * what the screen remembers about them.
 */

/** At most this many files per message (FR-7.11). */
const val MAX_ATTACHED_FILES = 10

/** The largest file that can be shared, 2 GiB (FR-7.12); the bridge says the same. */
const val MAX_SHARED_FILE_BYTES = 2L * 1024 * 1024 * 1024

/** A file the user chose in a system picker. [size] is null when the system did not say. */
data class PickedFile(val source: String, val name: String, val size: Long?)

/** Copies a picked file to a path of the app; false when it could not be read. */
fun interface FileCopier {
    suspend fun copy(source: String, target: String): Boolean
}

/** Where a chosen file is on its way into the message field. */
sealed interface AttachPhase {
    /** The app copies it from the picker; shown as "Checking…". */
    data object Copying : AttachPhase

    /** The engine has it as a chip. */
    data class Chip(val chip: FileChip) : AttachPhase

    /** Over 2 GB: refused at once, nothing was copied. */
    data object TooLarge : AttachPhase

    /** It could not be read from the phone. */
    data object Unreadable : AttachPhase
}

/** A file in the message field. [key] is the app's own, the chip id comes later. */
data class AttachedFile(val key: Long, val name: String, val size: Long?, val phase: AttachPhase) {
    val chipId: ULong?
        get() = (phase as? AttachPhase.Chip)?.chip?.id

    val ready: Boolean
        get() = (phase as? AttachPhase.Chip)?.chip?.state == FileChipState.Ready
}

/** What a file card asks the system to do with a downloaded file. */
enum class FileRequestKind { Open, Save }

/** [path] is inside the app's own storage; [name] was sanitised by the engine. */
data class FileRequest(val kind: FileRequestKind, val path: String, val name: String, val mime: String)

/** A file card changed: every message that carries it shows the new state. */
fun ChatLocal.fileCardChanged(card: FileCard): ChatLocal {
    if (messages.none { it.file?.shareId == card.shareId }) return this
    return copy(messages = messages.map { if (it.file?.shareId == card.shareId) it.copy(file = card) else it })
}

/** A chip of the engine changed; a sent one leaves the message field. */
fun ChatLocal.fileChipChanged(chip: FileChip): ChatLocal {
    if (attached.none { it.chipId == chip.id }) return this
    if (chip.state == FileChipState.Sent) return copy(attached = attached.filterNot { it.chipId == chip.id })
    return copy(
        attached = attached.map {
            if (it.chipId == chip.id) it.copy(size = chip.size?.toLong() ?: it.size, phase = AttachPhase.Chip(chip)) else it
        },
    )
}

/**
 * The files the user picked join the message field: up to [MAX_ATTACHED_FILES] in all, the rest
 * is refused. One over 2 GB is refused at once. Returns the new state, the files to copy and
 * whether some were refused for being too many.
 */
fun ChatLocal.filesPicked(files: List<PickedFile>, firstKey: Long): Triple<ChatLocal, List<Pair<Long, PickedFile>>, Boolean> {
    val room = (MAX_ATTACHED_FILES - attached.size).coerceAtLeast(0)
    val taken = files.take(room)
    val added = taken.mapIndexed { index, file ->
        val tooLarge = file.size != null && file.size > MAX_SHARED_FILE_BYTES
        AttachedFile(firstKey + index, file.name, file.size, if (tooLarge) AttachPhase.TooLarge else AttachPhase.Copying)
    }
    val toCopy = added.zip(taken).filter { (attached, _) -> attached.phase == AttachPhase.Copying }.map { (a, file) -> a.key to file }
    return Triple(copy(attached = attached + added), toCopy, files.size > room)
}

/** The copy of [key] is done (or failed): it becomes the engine's chip. */
fun ChatLocal.fileAttached(key: Long, chip: FileChip?): ChatLocal = copy(
    attached = attached.map {
        when {
            it.key != key -> it
            chip == null -> it.copy(phase = AttachPhase.Unreadable)
            else -> it.copy(size = chip.size?.toLong() ?: it.size, phase = AttachPhase.Chip(chip))
        }
    },
)

/** Whether a card offers "Download" (or "Retry") right now. */
fun FileCard.canDownload(): Boolean = !own && downloadBlock == null &&
    (state is FileCardState.Available || state is FileCardState.Failed || state is FileCardState.Cancelled)

/** Whether a card has a download that waits or runs, so "Cancel" is offered. */
fun FileCard.downloading(): Boolean =
    state is FileCardState.Requested || state is FileCardState.Queued || state is FileCardState.Downloading

/** The message whose card has [shareId]. */
fun List<ChatMessage>.cardOf(shareId: String): FileCard? = firstNotNullOfOrNull { it.file?.takeIf { card -> card.shareId == shareId } }

/** The type a card shows next to the size: the extension in capitals, as on the desktop. */
fun fileTypeLabel(name: String): String =
    name.substringAfterLast('.', "").takeIf { it.isNotEmpty() && it.length <= MAX_TYPE_CHARS && it != name }?.uppercase().orEmpty()

private const val MAX_TYPE_CHARS = 8

/** The short checksum of a card, "3f9a…c21e". */
fun shortChecksum(sha256: String): String =
    if (sha256.length <= SHORT_HASH_PART * 2) sha256 else sha256.take(SHORT_HASH_PART) + "…" + sha256.takeLast(SHORT_HASH_PART)

private const val SHORT_HASH_PART = 4
