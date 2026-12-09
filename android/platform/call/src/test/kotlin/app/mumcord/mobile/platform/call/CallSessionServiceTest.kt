// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.platform.call

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowService

/**
 * The voice session's foreground service in the cases the system punishes: a service started
 * with startForegroundService has to reach the foreground before it stops, or the system ends
 * the whole app (ForegroundServiceDidNotStartInTimeException, mobile issue #61).
 */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(shadows = [CallSessionServiceTest.RecordingService::class])
class CallSessionServiceTest {
    /** Records what the service asks the system for, in order, and can refuse the microphone type. */
    @Implements(Service::class)
    class RecordingService : ShadowService() {
        @Implementation
        override fun startForeground(id: Int, notification: Notification, foregroundServiceType: Int) {
            if (refuseMicrophone && foregroundServiceType and ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE != 0) {
                throw SecurityException("the microphone type is not allowed from the background")
            }
            super.startForeground(id, notification, foregroundServiceType)
            events += "foreground"
        }

        @Implementation
        override fun stopForeground(flags: Int) {
            super.stopForeground(flags)
            events += "background"
        }

        @Implementation
        override fun stopSelf() {
            super.stopSelf()
            events += "stopped"
        }

        @Implementation
        override fun stopSelf(startId: Int) {
            super.stopSelf(startId)
            events += "stopped"
        }

        companion object {
            val events = mutableListOf<String>()
            var refuseMicrophone = false
        }
    }

    private val app: Application = RuntimeEnvironment.getApplication()
    private val scope = TestScope(UnconfinedTestDispatcher())
    private val info = MutableStateFlow<CallInfo?>(null)
    private val connected = CallInfo(serverName = "Server", channelName = "Lobby", muted = false, deafened = false)

    @Before
    fun setUp() {
        RecordingService.events.clear()
        RecordingService.refuseMicrophone = false
        shadowOf(app).grantPermissions(Manifest.permission.RECORD_AUDIO)
    }

    @After
    fun tearDown() {
        scope.cancel()
    }

    @Test
    fun aSessionThatEndsBeforeItsServiceStartsStillLetsTheServiceReachTheForeground() {
        startSession()
        info.value = connected
        assertNotNull(shadowOf(app).nextStartedService)

        // The connection fails at once, before the system created the service.
        info.value = null
        val service = startServiceCommand()

        assertNull("stopping a service that is not yet in the foreground ends the app", shadowOf(app).nextStoppedService)
        assertEquals(listOf("foreground", "background", "stopped"), RecordingService.events)
        assertEquals(1, shadowOf(service).stopSelfId)
    }

    @Test
    fun aRefusedMicrophoneTypeIsTriedAgainWithoutIt() {
        RecordingService.refuseMicrophone = true
        startSession()
        info.value = connected
        val service = startServiceCommand()

        assertEquals(listOf("foreground"), RecordingService.events)
        assertEquals(ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL, service.foregroundServiceType)

        // The service in the foreground stops itself when the session ends.
        info.value = null
        assertNull(shadowOf(app).nextStoppedService)
        assertEquals(listOf("foreground", "background", "stopped"), RecordingService.events)
    }

    @Test
    fun aServiceWithoutASessionReachesTheForegroundBeforeItStops() {
        // A new process the system created for the service: no session exists.
        CallSession.active = null
        startServiceCommand()

        assertEquals(listOf("foreground", "background", "stopped"), RecordingService.events)
    }

    private fun startSession() {
        CallSession(
            context = app,
            info = info,
            actions = object : CallActions {
                override fun toggleMute() = Unit

                override fun toggleDeafen() = Unit

                override fun leave() = Unit

                override fun headsetButton() = Unit

                override fun systemMuted(muted: Boolean) = Unit
            },
            content = PendingIntent.getActivity(app, 0, Intent(), PendingIntent.FLAG_IMMUTABLE),
            onInterruption = {},
            scope = scope,
            log = {},
        )
    }

    private fun startServiceCommand(): CallSessionService =
        Robolectric.buildService(CallSessionService::class.java).create().startCommand(0, 1).get()
}
