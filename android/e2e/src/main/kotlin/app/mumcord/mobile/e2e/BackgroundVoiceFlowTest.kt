// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.e2e

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.test.platform.app.InstrumentationRegistry
import app.mumcord.mobile.MainActivity
import app.mumcord.mobile.platform.audio.AudioDirection
import app.mumcord.mobile.platform.audio.AudioProbe
import app.mumcord.mobile.ui.connected.PERSON_ROW_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_BAR_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_HOLD_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_LEAVE_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_LEVEL_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_MUTE_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_TILE_TEST_TAG
import app.mumcord.mobile.ui.connected.VOICE_VIEW_TEST_TAG
import app.mumcord.mobile.ui.servers.SERVER_CONNECT_TEST_TAG
import app.mumcord.mobile.ui.setup.TALK_MODE_PUSH_TO_TALK_TEST_TAG
import app.mumcord.mobile.ui.setup.TALK_MODE_VOICE_ACTIVITY_TEST_TAG
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

/**
 * A voice session goes on with the app in the background and with the screen locked (AC-5.8,
 * shortened; the time locked is the runner argument `lockSeconds`). The second person on the
 * host keeps talking once it has heard the phone; e2e/run.sh checks from its report that it
 * heard the phone for the whole time locked (voice activity and "Always on", AC-5.44) or not
 * at all (push-to-talk).
 * Expects fresh app data with local network access, the microphone and notifications granted.
 */
class BackgroundVoiceFlowTest {
    @get:Rule(order = 0)
    val requireServer = RequireTestServer()

    @get:Rule(order = 1)
    val compose = createAndroidComposeRule<MainActivity>()

    private val app by lazy { AppDriver(compose, requireServer.server) }
    private val phone = PhoneSystem()
    private val lockMillis =
        (InstrumentationRegistry.getArguments().getString("lockSeconds")?.toLong() ?: DEFAULT_LOCK_SECONDS) * 1_000

    @Before
    fun silenceTheMicrophone() = AudioProbe.replaceMicrophone(AudioProbe.Signal.Silence)

    @After
    fun giveThePhoneBack() {
        AudioProbe.replaceMicrophone(null)
        phone.unlock()
    }

    private fun connectAndJoinLobby(talkMode: String) {
        app.chooseTalkMode(talkMode)
        app.addServer()
        app.tapConnect()
        app.trustCertificate()
        app.awaitChannels()
        app.awaitOrFail("the second person ${VoiceChecks.PEER_NAME} in the channel list") {
            compose.onAllNodes(hasTestTag(PERSON_ROW_TEST_TAG) and hasText(VoiceChecks.PEER_NAME))
                .fetchSemanticsNodes().isNotEmpty()
        }
        app.joinLobby()
        app.await("the session's foreground service") { phone.serviceTypes() != null }
    }

    /**
     * Checks again and again for [millis] that the speaker plays the second person, and returns
     * how many frames the microphone stream delivered meanwhile. A check lasts two seconds and
     * fails at the first quarter of a second without the voice. On a busy emulator the speaker
     * drops out for a moment now and then (going to the home screen is such a moment), so a
     * failed check is allowed as long as the voice comes back: never [MAX_GAPS_IN_A_ROW] failed
     * checks in a row, and at most one check in ten over the whole time.
     */
    private fun listenFor(millis: Long, where: String): Long {
        val framesBefore = AudioProbe.frames(AudioDirection.Capture)
        val start = System.nanoTime()
        val end = start + millis * 1_000_000
        var checks = 0
        var gaps = 0
        var gapsInARow = 0
        while (System.nanoTime() < end) {
            checks += 1
            if (VoiceChecks.speakerLoudFor(VoiceChecks.STEADY_POLLS)) {
                gapsInARow = 0
            } else {
                gaps += 1
                gapsInARow += 1
                // When it happened, for the device checklist: a gap right at a change (home
                // screen, lock) may be the app's own.
                VoiceChecks.report("gap $where at ${(System.nanoTime() - start) / 1_000_000} ms after it began")
                GapEvidence.record(phone)
                assertTrue(
                    "The second person was not heard $where for $gapsInARow checks in a row (check $checks)",
                    gapsInARow < MAX_GAPS_IN_A_ROW,
                )
            }
        }
        VoiceChecks.report("listening $where: $gaps of $checks checks had a gap")
        assertTrue(
            "The second person must be heard $where, but $gaps of $checks checks had a gap",
            gaps <= maxOf(1, checks / 10),
        )
        return AudioProbe.frames(AudioDirection.Capture) - framesBefore
    }

    @Test
    fun withVoiceActivityBothDirectionsKeepWorkingInTheBackgroundAndWhileLocked() {
        connectAndJoinLobby(TALK_MODE_VOICE_ACTIVITY_TEST_TAG)
        AudioProbe.replaceMicrophone(AudioProbe.Signal.Speech)
        app.await("the second person's voice in what the speaker plays") {
            VoiceChecks.speakerLoudFor(VoiceChecks.STEADY_POLLS)
        }

        phone.device.pressHome()
        val backgroundFrames = listenFor(BACKGROUND_MILLIS, "with the app in the background")
        assertTrue("The microphone must keep running in the background", backgroundFrames > 0)

        phone.lock()
        val lockedFrames = listenFor(lockMillis, "with the screen locked")
        // 48 kHz; at least nine tenths of the time must have been recorded.
        assertTrue(
            "The microphone delivered only $lockedFrames frames in ${lockMillis / 1000} s locked",
            lockedFrames > lockMillis * 48 * 9 / 10,
        )
        VoiceChecks.report("lock: locked_ms=${lockMillis + BACKGROUND_MILLIS} microphone_frames=$lockedFrames")
        assertEquals("Still in the Lobby, neither muted nor deafened", false, phone.selfVoice()?.muted)

        phone.unlock()
        // The home button was pressed before locking: the notification brings the app back.
        phone.openShade()
        checkNotNull(phone.callNotification()) { "the session's notification is missing after unlocking" }.click()
        app.awaitOrFail("the voice view after tapping the notification") { app.exists(VOICE_VIEW_TEST_TAG) }
        compose.onNodeWithTag(VOICE_LEAVE_TEST_TAG).performClick()
        app.awaitOrFail("the server list after leaving") { app.exists(SERVER_CONNECT_TEST_TAG) }
        // Long enough for the second person to notice that the phone has gone.
        Thread.sleep(SPAN_END_MILLIS)
    }

    @Test
    fun withPushToTalkThePhoneStaysSilentWhileLockedAndStillPlaysTheOthers() {
        connectAndJoinLobby(TALK_MODE_PUSH_TO_TALK_TEST_TAG)
        compose.onNodeWithTag(VOICE_BAR_TEST_TAG).performTouchInput { swipeUp() }
        app.await("the hold-to-talk button of the voice view") { app.exists(VOICE_HOLD_TEST_TAG) }
        AudioProbe.replaceMicrophone(AudioProbe.Signal.Speech)

        // One press, so that the second person hears the phone once and talks from then on.
        val held = VoiceChecks.hold(compose, VOICE_HOLD_TEST_TAG, HOLD_MILLIS)
        VoiceChecks.report("ptt: held_ms=$held")
        app.await("the second person's answer in what the speaker plays") {
            VoiceChecks.speakerLoudFor(VoiceChecks.STEADY_POLLS)
        }

        // The voice stays at the microphone the whole time; only the button could send it.
        phone.lock()
        listenFor(lockMillis, "with the screen locked in push-to-talk mode")
        VoiceChecks.report("lock: locked_ms=$lockMillis")

        phone.unlock()
        app.awaitOrFail("the app on screen again") { app.exists(VOICE_HOLD_TEST_TAG) }
        Thread.sleep(SPAN_END_MILLIS)
        compose.onNodeWithTag(VOICE_LEAVE_TEST_TAG).performClick()
        app.awaitOrFail("the server list after leaving") { app.exists(SERVER_CONNECT_TEST_TAG) }
    }

    /** Whether the user's own tile of the voice view shows them talking. */
    private fun shownAsTalking(): Boolean = compose
        .onAllNodes(
            hasTestTag(VOICE_TILE_TEST_TAG) and hasContentDescription(OWN_TILE, substring = true) and
                hasStateDescription(TALKING),
        )
        .fetchSemanticsNodes().isNotEmpty()

    /**
     * "Always on" (AC-5.44) is chosen in the voice view, as the first start only offers voice
     * activity and push-to-talk. From then on the second person hears the phone although
     * nothing is held, also while the screen is locked, and a mute stops it. A silent
     * microphone is sent too, which only this mode does: the user still counts as talking.
     * e2e/run.sh checks that the second person heard the phone three separate times (until the
     * microphone went silent, until the mute, and from unmuting on) and the last time for as
     * long as the screen was locked.
     */
    @Test
    fun withAlwaysOnChosenInTheVoiceViewThePhoneIsHeardWithoutAButtonAlsoWhileLockedAndAMuteStopsIt() {
        connectAndJoinLobby(TALK_MODE_PUSH_TO_TALK_TEST_TAG)
        compose.onNodeWithTag(VOICE_BAR_TEST_TAG).performTouchInput { swipeUp() }
        app.await("the hold-to-talk button of the voice view") { app.exists(VOICE_HOLD_TEST_TAG) }
        AudioProbe.replaceMicrophone(AudioProbe.Signal.Speech)
        // Still push-to-talk and nothing held: the second person would answer on hearing it.
        app.await("the engine's own sounds to end") { VoiceChecks.speakerQuietFor(VoiceChecks.STEADY_POLLS) }
        assertTrue(
            "Nothing may be sent in push-to-talk mode while the button is not held",
            VoiceChecks.speakerQuietFor(QUIET_POLLS_BEFORE_ALWAYS_ON),
        )

        compose.onNodeWithText(ALWAYS_ON).performClick()
        app.await("the microphone level in place of the hold-to-talk button") {
            app.exists(VOICE_LEVEL_TEST_TAG) && !app.exists(VOICE_HOLD_TEST_TAG)
        }
        // Nothing is touched: the second person hears the phone and talks from now on.
        app.await("the second person's answer in what the speaker plays") {
            VoiceChecks.speakerLoudFor(VoiceChecks.STEADY_POLLS)
        }
        app.await("the user's own tile to show them talking") { shownAsTalking() }

        AudioProbe.replaceMicrophone(AudioProbe.Signal.Silence)
        // Long enough for voice activity to have closed the microphone, and for the second
        // person to notice that the phone has gone silent.
        Thread.sleep(SPAN_END_MILLIS)
        repeat(TALKING_POLLS) {
            assertTrue("With a silent microphone the user must still count as talking", shownAsTalking())
            Thread.sleep(VoiceChecks.POLL_MILLIS)
        }
        AudioProbe.replaceMicrophone(AudioProbe.Signal.Speech)
        Thread.sleep(HEARD_AGAIN_MILLIS)

        // Mute: the microphone stream stops, so nothing can be sent; listening goes on.
        compose.onNodeWithTag(VOICE_MUTE_TEST_TAG).performClick()
        app.await("the microphone stream to stop after muting") { VoiceChecks.microphoneFramesIn(1_000) == 0L }
        app.await("the user's own tile to stop showing them talking") { !shownAsTalking() }
        app.await("the second person's voice from the speaker while muted") {
            VoiceChecks.speakerLoudFor(VoiceChecks.STEADY_POLLS)
        }
        compose.onNodeWithTag(VOICE_MUTE_TEST_TAG).performClick()
        app.await("the microphone stream to run again after unmuting") { VoiceChecks.microphoneFramesIn(500) > 0 }
        app.await("the user's own tile to show them talking again") { shownAsTalking() }

        phone.lock()
        val lockedFrames = listenFor(lockMillis, "with the screen locked in \"Always on\" mode")
        // 48 kHz; at least nine tenths of the time must have been recorded.
        assertTrue(
            "The microphone delivered only $lockedFrames frames in ${lockMillis / 1000} s locked",
            lockedFrames > lockMillis * 48 * 9 / 10,
        )
        VoiceChecks.report("lock: locked_ms=$lockMillis")

        phone.unlock()
        app.awaitOrFail("the app on screen again") { app.exists(VOICE_LEVEL_TEST_TAG) }
        assertTrue("\"Always on\" has no hold-to-talk button", !app.exists(VOICE_HOLD_TEST_TAG))
        compose.onNodeWithTag(VOICE_LEAVE_TEST_TAG).performClick()
        app.awaitOrFail("the server list after leaving") { app.exists(SERVER_CONNECT_TEST_TAG) }
        // Long enough for the second person to notice that the phone has gone.
        Thread.sleep(SPAN_END_MILLIS)
    }

    private companion object {
        const val DEFAULT_LOCK_SECONDS = 180L
        const val BACKGROUND_MILLIS = 20_000L
        const val MAX_GAPS_IN_A_ROW = 4
        const val HOLD_MILLIS = 4_000L
        const val ALWAYS_ON = "Always on"
        const val OWN_TILE = "(you)"
        const val TALKING = "Talking"

        /** Six seconds: three times what the second person needs to answer. */
        const val QUIET_POLLS_BEFORE_ALWAYS_ON = 24

        /** Two seconds of looking at the user's own tile. */
        const val TALKING_POLLS = 8

        /** Long enough for the second person to hear the phone as a new stretch of voice. */
        const val HEARD_AGAIN_MILLIS = 3_000L
        /** Well over the silence after which the second person reports a stretch as over (0.6 s). */
        const val SPAN_END_MILLIS = 3_000L
    }
}
