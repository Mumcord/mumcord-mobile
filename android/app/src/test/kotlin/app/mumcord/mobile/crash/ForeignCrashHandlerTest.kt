// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.crash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ForeignCrashHandlerTest {
    private val thread = Thread("crash-test")
    private val recorded = mutableListOf<Pair<String, String>>()
    private val handedOn = mutableListOf<Throwable>()
    private val next = Thread.UncaughtExceptionHandler { _, e -> handedOn += e }

    @Test
    fun anUncaughtExceptionIsSavedAndThenHandedToTheSystem() {
        val handler = ForeignCrashHandler(record = { cause, stack -> recorded += cause to stack }, log = {}, next = next)
        val error = IllegalStateException("boom", RuntimeException("inner"))

        handler.uncaughtException(thread, error)

        val (cause, stack) = recorded.single()
        assertEquals("java.lang.IllegalStateException: boom", cause)
        assertTrue(stack, stack.contains("at app.mumcord.mobile.crash.ForeignCrashHandlerTest"))
        assertTrue(stack, stack.contains("Caused by: java.lang.RuntimeException"))
        assertSame(error, handedOn.single())
    }

    @Test
    fun theSystemStillEndsTheAppWhenSavingFails() {
        val logged = mutableListOf<String>()
        val handler = ForeignCrashHandler(record = { _, _ -> error("no crash folder") }, log = { logged += it }, next = next)
        val error = IllegalStateException("boom")

        handler.uncaughtException(thread, error)

        assertSame(error, handedOn.single())
        assertEquals(listOf("saving the crash report failed: IllegalStateException"), logged)
    }
}
