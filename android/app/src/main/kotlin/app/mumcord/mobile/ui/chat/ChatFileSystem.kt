// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.ui.chat

import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

private const val TAG = "ChatFiles"
private const val FALLBACK_MIME = "application/octet-stream"

/** The name and size of a file the user chose; the system's names are untrusted and only shown. */
internal fun describeFile(context: Context, uri: Uri): PickedFile {
    var name: String? = null
    var size: Long? = null
    try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameColumn >= 0 && !cursor.isNull(nameColumn)) name = cursor.getString(nameColumn)
                    if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) size = cursor.getLong(sizeColumn)
                }
            }
    } catch (e: SecurityException) {
        Log.w(TAG, "reading the name of a chosen file was refused", e)
    }
    return PickedFile(uri.toString(), name?.takeIf { it.isNotBlank() } ?: uri.lastPathSegment ?: "file", size)
}

/**
 * Copies a file from a picker into the app. The picker lends it only for a short time, so the
 * share works from this copy, which the engine deletes when the share ends (FR-5.114).
 */
class ContentResolverCopier(private val resolver: ContentResolver) : FileCopier {
    override suspend fun copy(source: String, target: String): Boolean = withContext(Dispatchers.IO) {
        val file = File(target)
        try {
            val input = resolver.openInputStream(source.toUri()) ?: return@withContext false
            input.use { from -> file.outputStream().use { to -> from.copyTo(to) } }
            true
        } catch (e: IOException) {
            // No file name in the log: it may be personal.
            Log.w(TAG, "copying a chosen file failed", e)
            file.delete()
            false
        } catch (e: SecurityException) {
            Log.w(TAG, "reading a chosen file was refused", e)
            file.delete()
            false
        }
    }
}

/** The type the system knows for [name]; the sender's own type is display only and untrusted. */
private fun systemMime(name: String): String =
    MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: FALLBACK_MIME

/**
 * Hands a downloaded file to the system: "Open" shows it in another app (the system asks which
 * one), "Save" opens the system's save dialog, where the user can also choose the pictures or
 * videos folder. Calls [onDone] with what to tell the user, if anything.
 */
@Composable
fun FileRequestEffect(request: FileRequest, onDone: (ChatNotice?) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val currentOnDone by rememberUpdatedState(onDone)
    val mime = systemMime(request.name)
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(mime)) { target ->
        if (target == null) {
            currentOnDone(null)
            return@rememberLauncherForActivityResult
        }
        scope.launch {
            val saved = withContext(Dispatchers.IO) { saveCopy(context.contentResolver, File(request.path), target) }
            currentOnDone(if (saved) ChatNotice.FileSaved else ChatNotice.FileNotSaved)
        }
    }
    LaunchedEffect(request) {
        when (request.kind) {
            FileRequestKind.Open -> currentOnDone(openFile(context, File(request.path), mime))
            FileRequestKind.Save -> try {
                save.launch(request.name)
            } catch (_: ActivityNotFoundException) {
                currentOnDone(ChatNotice.FileNotSaved)
            }
        }
    }
}

private fun openFile(context: Context, file: File, mime: String): ChatNotice? {
    if (!file.isFile) return ChatNotice.FileGone
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val view = Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, mime)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    return try {
        context.startActivity(Intent.createChooser(view, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        null
    } catch (_: ActivityNotFoundException) {
        ChatNotice.NoFileViewer
    }
}

private fun saveCopy(resolver: ContentResolver, file: File, target: Uri): Boolean =
    try {
        val output = resolver.openOutputStream(target) ?: return false
        output.use { to -> file.inputStream().use { from -> from.copyTo(to) } }
        true
    } catch (e: IOException) {
        Log.w(TAG, "saving a downloaded file failed", e)
        false
    } catch (e: SecurityException) {
        Log.w(TAG, "saving a downloaded file was refused", e)
        false
    }
