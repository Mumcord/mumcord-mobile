// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import app.mumcord.mobile.bridge.FileCard
import app.mumcord.mobile.bridge.FileCardState
import app.mumcord.mobile.bridge.FileChipError
import app.mumcord.mobile.bridge.FileChipState
import app.mumcord.mobile.bridge.FileDownloadBlock
import app.mumcord.mobile.bridge.FileFailure
import app.mumcord.mobile.bridge.FileRelayProblem
import app.mumcord.mobile.bridge.FileSharingUnavailable
import app.mumcord.mobile.bridge.FileUnavailableReason
import app.mumcord.mobile.bridge.ShareEndReason
import app.mumcord.mobile.design.components.MumcordBanner
import app.mumcord.mobile.design.components.MumcordBannerTone
import app.mumcord.mobile.design.components.MumcordButton
import app.mumcord.mobile.design.components.MumcordButtonStyle
import app.mumcord.mobile.design.components.MumcordIcon
import app.mumcord.mobile.design.components.MumcordIconButton
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordRadius
import app.mumcord.mobile.design.tokens.MumcordSpace
import app.mumcord.mobile.ui.common.Paragraph
import app.mumcord.mobile.ui.common.SheetOverlay
import kotlin.math.ceil

const val FILE_CARD_TEST_TAG = "file-card"
const val FILE_DOWNLOAD_TEST_TAG = "file-download"
const val FILE_CANCEL_TEST_TAG = "file-cancel"
const val FILE_OPEN_TEST_TAG = "file-open"
const val FILE_SAVE_TEST_TAG = "file-save"
const val FILE_STOP_SHARING_TEST_TAG = "file-stop-sharing"
const val FILE_CHIP_TEST_TAG = "file-chip"
const val FILE_CONFIRM_TEST_TAG = "file-confirm"
const val FILE_CONFIRM_DOWNLOAD_TEST_TAG = "file-confirm-download"
const val ATTACH_FILE_TEST_TAG = "attach-file"
const val ATTACH_MEDIA_FILE_TEST_TAG = "attach-media-file"
const val ATTACH_FILES_NOTE_TEST_TAG = "attach-files-note"

private val FILE_ICON_BOX = 40.dp
private val CHIP_MAX_WIDTH = 220.dp
private val PROGRESS_HEIGHT = 4.dp
private const val MS_PER_MINUTE = 60_000.0
private const val MINUTES_PER_HOUR = 60

@Composable
private fun fileSize(bytes: Long): String = Formatter.formatShortFileSize(LocalContext.current, bytes)

/** The desktop's reasons why files cannot be shared on a server (FR-7.9). */
@Composable
fun FileSharingUnavailable.text(): String = stringResource(
    when (this) {
        FileSharingUnavailable.NO_RELAY -> R.string.files_no_relay
        FileSharingUnavailable.RELAY_NO_FILES -> R.string.files_relay_no_files
        FileSharingUnavailable.NO_CERTIFICATE -> R.string.files_no_certificate
        FileSharingUnavailable.PEER_TO_PEER_OFF -> R.string.files_p2p_off
        FileSharingUnavailable.PEER_TO_PEER_DIRECT_ONLY -> R.string.files_p2p_direct_only
    },
)

@Composable
private fun FileDownloadBlock.text(): String? = when (this) {
    FileDownloadBlock.Own -> null
    is FileDownloadBlock.Unavailable -> reason.text()
    FileDownloadBlock.ReceiveOff -> stringResource(R.string.file_receive_off)
    is FileDownloadBlock.TooLarge -> stringResource(R.string.file_over_limit, fileSize(limitBytes.toLong()))
    FileDownloadBlock.AnotherDownload -> stringResource(R.string.file_another_download)
}

@Composable
private fun FileFailure.text(sender: String): String = when (this) {
    FileFailure.NoAnswer -> stringResource(R.string.file_fail_no_answer, sender)
    FileFailure.Busy -> stringResource(R.string.file_fail_busy, sender)
    is FileFailure.RelayConnect -> stringResource(
        when (problem) {
            FileRelayProblem.REGISTERED_ONLY -> R.string.file_fail_relay_registered
            FileRelayProblem.BUSY -> R.string.file_fail_relay_busy
            FileRelayProblem.PEER_CANNOT_RELAY -> R.string.file_fail_relay_peer
            FileRelayProblem.REFUSED -> R.string.file_fail_relay_refused
            FileRelayProblem.NOT_REACHABLE, null -> R.string.file_fail_relay_unreachable
        },
    )
    FileFailure.Stalled -> stringResource(R.string.file_fail_stalled)
    FileFailure.ConnectionLost -> stringResource(R.string.file_fail_connection)
    FileFailure.NoSpace -> stringResource(R.string.file_fail_space)
    // The system's text says nothing to a person; the plain words do.
    is FileFailure.WriteFailed -> stringResource(R.string.file_fail_write)
}

/** The line under a received card's name: what it is doing, or why it cannot be downloaded. */
@Composable
private fun FileCard.receivedStatus(): String = when (val state = state) {
    FileCardState.Available -> downloadBlock?.text() ?: stringResource(R.string.file_available_while, senderName)
    is FileCardState.Unavailable -> when (state.reason) {
        FileUnavailableReason.SENDER_OFFLINE -> stringResource(R.string.file_sender_offline, senderName)
        FileUnavailableReason.ENDED -> stringResource(R.string.file_sharing_ended)
        FileUnavailableReason.EXPIRED -> stringResource(R.string.file_expired)
    }
    FileCardState.Requested -> stringResource(R.string.file_requested, senderName)
    is FileCardState.Queued -> stringResource(R.string.file_queued, state.position.toInt())
    is FileCardState.Downloading -> {
        val percent = percentOf(state.received.toLong(), size.toLong())
        val progress = stringResource(R.string.file_progress, percent, fileSize(state.received.toLong()), fileSize(size.toLong()))
        if (state.bytesPerSec > 0u) {
            val secondsLeft = ((size - state.received).toLong() / state.bytesPerSec.toLong()).coerceAtLeast(0)
            stringResource(R.string.file_speed, progress, fileSize(state.bytesPerSec.toLong()), secondsLeft)
        } else {
            progress
        }
    }
    FileCardState.Checking -> stringResource(R.string.file_checking)
    FileCardState.Done -> stringResource(R.string.file_done)
    FileCardState.Mismatch -> stringResource(R.string.file_mismatch)
    is FileCardState.Failed -> stringResource(R.string.file_failed, state.reason.text(senderName))
    FileCardState.Cancelled -> stringResource(R.string.file_cancelled)
}

/** The line of an own card: lifetime, downloads, the running transfer and who waits (FR-7.16). */
@Composable
private fun FileCard.ownStatus(nowMs: Long): String {
    val share = share ?: return ""
    if (!share.active) {
        return if (share.endReason == ShareEndReason.FILE_CHANGED) {
            stringResource(R.string.file_changed_on_disk)
        } else {
            stringResource(R.string.file_sharing_ended)
        }
    }
    val parts = mutableListOf(expiresText(expiresAtMs - nowMs))
    if (share.downloadedBy.isNotEmpty()) {
        parts += pluralStringResource(R.plurals.file_downloaded_count, share.downloadedBy.size, share.downloadedBy.size)
    }
    share.sendingTo?.let { parts += stringResource(R.string.file_sending_to, it, share.sendingPercent.toInt()) }
    if (share.waiting > 0u) parts += pluralStringResource(R.plurals.file_waiting, share.waiting.toInt(), share.waiting.toInt())
    return parts.joinToString(" · ")
}

@Composable
private fun expiresText(leftMs: Long): String {
    val minutes = ceil(leftMs.coerceAtLeast(0) / MS_PER_MINUTE).toInt()
    return if (minutes >= MINUTES_PER_HOUR) {
        stringResource(R.string.file_expires_hours, minutes / MINUTES_PER_HOUR)
    } else {
        stringResource(R.string.file_expires_minutes, minutes)
    }
}

private fun percentOf(part: Long, whole: Long): Int = if (whole <= 0) 100 else (part * 100 / whole).toInt().coerceIn(0, 100)

/**
 * A shared file in the chat (FR-5.112, FR-5.113, mockups 2 … 5 of the desktop): type, name,
 * size, the short checksum with Copy, the state, and the action that fits it. The sender's own
 * card shows the share instead, with "Stop sharing" (FR-7.16).
 */
@Composable
fun FileCardItem(card: FileCard, actions: ChatController, nowMs: Long = System.currentTimeMillis()) {
    val colors = MumcordTheme.colors
    val clipboard = LocalClipboardManager.current
    val status = if (card.own) card.ownStatus(nowMs) else card.receivedStatus()
    val type = fileTypeLabel(card.name)
    val sizeLine = listOf(fileSize(card.size.toLong()), type).filter { it.isNotEmpty() }.joinToString(" · ")
    val label = stringResource(R.string.file_card_label, card.name, fileSize(card.size.toLong()), card.senderName, status)
    val problem = card.state is FileCardState.Mismatch || card.state is FileCardState.Failed
    Column(
        verticalArrangement = Arrangement.spacedBy(MumcordSpace.s1),
        modifier = Modifier
            .padding(top = 2.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(MumcordRadius.md))
            .background(colors.bgElevated)
            .border(1.dp, colors.border, RoundedCornerShape(MumcordRadius.md))
            .padding(MumcordSpace.s3)
            .testTag(FILE_CARD_TEST_TAG)
            .semantics {
                contentDescription = label
                liveRegion = LiveRegionMode.Polite
            },
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s3), verticalAlignment = Alignment.CenterVertically) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier.size(FILE_ICON_BOX).clip(RoundedCornerShape(MumcordRadius.sm)).background(colors.bgHover),
            ) {
                MumcordIcon(MumcordIcons.Paperclip, contentDescription = null, tint = colors.textSecondary)
            }
            Column(Modifier.weight(1f)) {
                // Sanitised by the engine, still shown as plain characters.
                BasicText(
                    card.name,
                    style = MumcordTheme.typography.bodyStrong.copy(color = colors.text),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                BasicText(sizeLine, style = MumcordTheme.typography.caption.copy(color = colors.textMuted))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2)) {
            val fullHash = stringResource(R.string.file_checksum_full, card.sha256)
            BasicText(
                text = if (card.state == FileCardState.Done) {
                    stringResource(R.string.file_checksum, card.sha256)
                } else {
                    stringResource(R.string.file_checksum, shortChecksum(card.sha256))
                },
                style = MumcordTheme.typography.caption.copy(color = colors.textSecondary, fontFamily = FontFamily.Monospace),
                modifier = Modifier.weight(1f, fill = false).semantics { contentDescription = fullHash },
            )
            MumcordButton(
                text = stringResource(R.string.file_copy),
                onClick = { clipboard.setText(AnnotatedString(card.sha256)) },
                style = MumcordButtonStyle.Ghost,
                small = true,
            )
        }
        (card.state as? FileCardState.Downloading)?.let { downloading ->
            ProgressLine(percentOf(downloading.received.toLong(), card.size.toLong()))
        }
        BasicText(
            text = status,
            style = MumcordTheme.typography.small.copy(
                color = when {
                    problem -> colors.danger
                    card.state == FileCardState.Done -> colors.success
                    else -> colors.textSecondary
                },
            ),
        )
        if (card.state == FileCardState.Done) {
            BasicText(stringResource(R.string.file_matches), style = MumcordTheme.typography.caption.copy(color = colors.success))
        }
        FileCardActions(card, actions)
    }
}

@Composable
private fun ProgressLine(percent: Int) {
    val colors = MumcordTheme.colors
    Box(
        Modifier
            .fillMaxWidth()
            .height(PROGRESS_HEIGHT)
            .clip(RoundedCornerShape(PROGRESS_HEIGHT))
            .background(colors.bgHover)
            .semantics { progressBarRangeInfo = ProgressBarRangeInfo(percent / 100f, 0f..1f) },
    ) {
        Box(
            Modifier
                .fillMaxWidth(percent / 100f)
                .height(PROGRESS_HEIGHT)
                .background(colors.accent),
        )
    }
}

@Composable
private fun FileCardActions(card: FileCard, actions: ChatController) {
    Row(horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2), modifier = Modifier.fillMaxWidth()) {
        when {
            card.own -> if (card.share?.active == true) {
                MumcordButton(
                    text = stringResource(R.string.file_stop_sharing),
                    onClick = { actions.stopSharing(card.shareId) },
                    style = MumcordButtonStyle.Secondary,
                    small = true,
                    modifier = Modifier.testTag(FILE_STOP_SHARING_TEST_TAG),
                )
            }
            card.downloading() -> MumcordButton(
                text = stringResource(R.string.action_cancel),
                onClick = { actions.cancelDownload(card.shareId) },
                style = MumcordButtonStyle.Secondary,
                small = true,
                modifier = Modifier.testTag(FILE_CANCEL_TEST_TAG),
            )
            card.state == FileCardState.Done -> {
                MumcordButton(
                    text = stringResource(R.string.file_open),
                    onClick = { actions.handOver(card, FileRequestKind.Open) },
                    small = true,
                    modifier = Modifier.testTag(FILE_OPEN_TEST_TAG),
                )
                MumcordButton(
                    text = stringResource(R.string.file_save),
                    onClick = { actions.handOver(card, FileRequestKind.Save) },
                    style = MumcordButtonStyle.Secondary,
                    small = true,
                    modifier = Modifier.testTag(FILE_SAVE_TEST_TAG),
                )
            }
            card.state == FileCardState.Available || card.state is FileCardState.Failed ||
                card.state == FileCardState.Cancelled -> {
                val reason = card.downloadBlock?.text()
                MumcordButton(
                    text = stringResource(if (card.state is FileCardState.Failed) R.string.file_retry else R.string.file_download),
                    onClick = { actions.askDownload(card.shareId) },
                    small = true,
                    enabled = card.canDownload(),
                    modifier = Modifier
                        .testTag(FILE_DOWNLOAD_TEST_TAG)
                        .semantics { if (reason != null) stateDescription = reason },
                )
            }
            else -> Unit
        }
    }
}

/**
 * The chosen files above the message field (mockup 1b of the desktop): name, size, "Checking…"
 * and the reason a file cannot be shared; each can be taken out again. On mobile data the
 * row says so, since a share uploads the file to everyone who downloads it.
 */
@Composable
fun AttachedFiles(files: List<AttachedFile>, onMobileData: Boolean, onRemove: (Long) -> Unit) {
    if (files.isEmpty()) return
    val colors = MumcordTheme.colors
    Column(
        Modifier
            .fillMaxWidth()
            .background(colors.bgChat)
            .padding(horizontal = MumcordSpace.s3, vertical = MumcordSpace.s1),
    ) {
        if (onMobileData) {
            BasicText(
                stringResource(R.string.files_mobile_data),
                style = MumcordTheme.typography.caption.copy(color = colors.warning),
                modifier = Modifier.padding(bottom = MumcordSpace.s1),
            )
        }
        Row(
            horizontalArrangement = Arrangement.spacedBy(MumcordSpace.s2),
            modifier = Modifier.horizontalScroll(rememberScrollState()),
        ) {
            files.forEach { file -> AttachedChip(file, onRemove) }
        }
    }
}

@Composable
private fun AttachedChip(file: AttachedFile, onRemove: (Long) -> Unit) {
    val colors = MumcordTheme.colors
    val (line, problem) = chipLine(file)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .widthIn(max = CHIP_MAX_WIDTH)
            .clip(RoundedCornerShape(MumcordRadius.md))
            .background(colors.bgElevated)
            .border(1.dp, if (problem) colors.danger else colors.border, RoundedCornerShape(MumcordRadius.md))
            .padding(start = MumcordSpace.s3)
            .testTag(FILE_CHIP_TEST_TAG),
    ) {
        Column(Modifier.weight(1f, fill = false).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
            // The name the system gave the file, shown as plain characters.
            BasicText(
                file.name,
                style = MumcordTheme.typography.smallStrong.copy(color = colors.text),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            BasicText(
                line,
                style = MumcordTheme.typography.caption.copy(color = if (problem) colors.danger else colors.textMuted),
                maxLines = 2,
            )
        }
        MumcordIconButton(MumcordIcons.X, stringResource(R.string.file_chip_remove, file.name), { onRemove(file.key) })
    }
}

/** What a chip says under its name, and whether that is a problem. */
@Composable
private fun chipLine(file: AttachedFile): Pair<String, Boolean> {
    val size = file.size?.let { fileSize(it) }
    return when (val phase = file.phase) {
        AttachPhase.Copying -> stringResource(R.string.file_chip_checking) to false
        AttachPhase.TooLarge -> stringResource(R.string.file_chip_too_large, file.name) to true
        AttachPhase.Unreadable -> stringResource(R.string.file_chip_unreadable, file.name) to true
        is AttachPhase.Chip -> when (val state = phase.chip.state) {
            FileChipState.Ready, FileChipState.Sent -> size.orEmpty() to false
            is FileChipState.Checking -> stringResource(
                R.string.file_chip_checking_percent,
                percentOf(state.done.toLong(), state.total.toLong()),
            ) to false
            is FileChipState.Failed -> when (val error = state.error) {
                FileChipError.TooLarge -> stringResource(R.string.file_chip_too_large, file.name)
                FileChipError.Unreadable -> stringResource(R.string.file_chip_unreadable, file.name)
                // The server's own words, untrusted, shown as plain characters.
                is FileChipError.ServerRefused -> stringResource(R.string.file_chip_refused, error.detail)
                is FileChipError.Other -> stringResource(R.string.file_chip_failed, file.name)
            } to true
        }
    }
}

/**
 * The confirmation before a download (FR-5.112, FR-7.22): name, size, sender and the full
 * checksum; nothing of the file is loaded before "Download". For a program or script the
 * warning takes its place, with "Don't download" first.
 */
@Composable
fun DownloadFileSheet(sheet: ChatSheet.DownloadFile, actions: ChatController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    val card = sheet.card
    val colors = MumcordTheme.colors
    val title = stringResource(if (card.risky) R.string.file_risky_title else R.string.file_confirm_title)
    SheetOverlay(title, actions::cancelDownloadAsk, topInsets, bottomInsets) {
        Column(verticalArrangement = Arrangement.spacedBy(MumcordSpace.s2), modifier = Modifier.testTag(FILE_CONFIRM_TEST_TAG)) {
            if (card.risky) {
                MumcordBanner(
                    text = stringResource(R.string.file_risky, card.name, card.senderName),
                    tone = MumcordBannerTone.Warning,
                    icon = MumcordIcons.Alert,
                    horizontalMargin = MumcordSpace.s1,
                )
            }
            DetailLine(stringResource(R.string.file_confirm_name), card.name)
            DetailLine(
                stringResource(R.string.file_confirm_size),
                fileSize(card.size.toLong()) + if (sheet.onMobileData) " · " + stringResource(R.string.files_mobile_data) else "",
                emphasis = sheet.onMobileData,
            )
            DetailLine(stringResource(R.string.file_confirm_from), card.senderName)
            DetailLine(stringResource(R.string.file_confirm_checksum), card.sha256, monospace = true)
            BasicText(stringResource(R.string.file_confirm_storage), style = MumcordTheme.typography.caption.copy(color = colors.textMuted))
        }
        if (card.risky) {
            MumcordButton(stringResource(R.string.file_dont_download), actions::cancelDownloadAsk, Modifier.fillMaxWidth())
            MumcordButton(
                stringResource(R.string.file_download_anyway),
                actions::confirmDownload,
                Modifier.fillMaxWidth().testTag(FILE_CONFIRM_DOWNLOAD_TEST_TAG),
                style = MumcordButtonStyle.Secondary,
            )
        } else {
            MumcordButton(
                stringResource(R.string.file_download),
                actions::confirmDownload,
                Modifier.fillMaxWidth().testTag(FILE_CONFIRM_DOWNLOAD_TEST_TAG),
            )
            MumcordButton(
                stringResource(R.string.action_cancel),
                actions::cancelDownloadAsk,
                Modifier.fillMaxWidth(),
                style = MumcordButtonStyle.Secondary,
            )
        }
    }
}

/** The warning once more before a downloaded program or script is opened (FR-7.29). */
@Composable
fun OpenRiskyFileSheet(sheet: ChatSheet.OpenRiskyFile, actions: ChatController, topInsets: WindowInsets, bottomInsets: WindowInsets) {
    SheetOverlay(stringResource(R.string.file_risky_title), actions::dismissSheet, topInsets, bottomInsets) {
        Paragraph(stringResource(R.string.file_risky, sheet.card.name, sheet.card.senderName))
        MumcordButton(stringResource(R.string.file_dont_open), actions::dismissSheet, Modifier.fillMaxWidth())
        MumcordButton(
            stringResource(R.string.file_open_anyway),
            actions::confirmOpen,
            Modifier.fillMaxWidth(),
            style = MumcordButtonStyle.Secondary,
        )
    }
}

@Composable
private fun DetailLine(label: String, value: String, monospace: Boolean = false, emphasis: Boolean = false) {
    val colors = MumcordTheme.colors
    val style = MumcordTheme.typography.body.copy(color = if (emphasis) colors.warning else colors.text)
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
        BasicText(label, style = MumcordTheme.typography.caption.copy(color = colors.textMuted))
        // Untrusted text from the offer, shown as plain characters.
        BasicText(value, style = if (monospace) style.copy(fontFamily = FontFamily.Monospace) else style)
    }
}

/** Remembers the reason line of the attach menu's file rows, if any. */
@Composable
fun attachFilesNote(unavailable: FileSharingUnavailable?, onMobileData: Boolean): String? {
    val reason = unavailable?.text()
    val mobile = stringResource(R.string.files_mobile_data).takeIf { onMobileData && unavailable == null }
    return remember(reason, mobile) { reason ?: mobile }
}
