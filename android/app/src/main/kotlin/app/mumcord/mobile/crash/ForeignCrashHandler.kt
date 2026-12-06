// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.crash

/**
 * Saves an uncaught Kotlin or Java exception as a crash report through the engine (FR-5.103),
 * then hands it on to the handler that was there before, which ends the app as Android always
 * does. [record] gets the exception's first line and its full stack trace; the engine keeps only
 * the exception types and the frames.
 */
class ForeignCrashHandler(
    private val record: (cause: String, stack: String) -> Unit,
    private val log: (String) -> Unit,
    private val next: Thread.UncaughtExceptionHandler?,
) : Thread.UncaughtExceptionHandler {
    override fun uncaughtException(thread: Thread, error: Throwable) {
        try {
            record(error.toString(), error.stackTraceToString())
        } catch (failure: Throwable) {
            // The app is ending either way; the crash must still reach the system's handler.
            log("saving the crash report failed: ${failure.javaClass.simpleName}")
        }
        next?.uncaughtException(thread, error)
    }
}
