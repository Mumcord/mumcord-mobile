// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.platform.call

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.os.IBinder
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/**
 * Keeps a voice session alive in the background and shows it to the phone system as a call
 * (FR-5.30 to FR-5.32). While [info] has a value there is a foreground service with the
 * session's notification and a self-managed call; both end with the session.
 *
 * The service is only ever started when a session begins or the app comes on screen: the
 * system refuses a service that uses the microphone when it is started from the background.
 * A refused start is tried again by [onAppVisible].
 *
 * @param info the session, or null while there is none.
 * @param content opens the app on the voice view when the notification is tapped.
 * @param onInterruption receives what the phone reports about calls; see [Interruptions].
 * @param treatAsHeadset see [endRequestMeans]; only a debug build ever says true.
 * @param scope lives as long as the process and runs on the main thread.
 */
class CallSession(
    context: Context,
    private val info: StateFlow<CallInfo?>,
    internal val actions: CallActions,
    private val content: PendingIntent,
    private val onInterruption: (InterruptionEvent) -> Unit,
    private val scope: CoroutineScope,
    private val log: (String) -> Unit,
    private val treatAsHeadset: () -> Boolean = { false },
) {
    private val context = context.applicationContext
    private val notifications = this.context.getSystemService(NotificationManager::class.java)
    private val audioManager = this.context.getSystemService(AudioManager::class.java)
    private val outputState = MutableStateFlow(OutputState())
    private val devices = DeviceOutputs(this.context, log) { outputState.value = it }
    private val telecom = TelecomCall(
        TelecomCallAdder(this.context),
        scope,
        log,
        object : CallListener {
            override fun onHeld(held: Boolean) {
                this@CallSession.held = held
                onInterruption(InterruptionEvent.CallHeld(held))
            }

            override fun onEndRequested(): Boolean =
                when (endRequestMeans(outputState.value.current, treatAsHeadset())) {
                    EndRequest.ToggleMute -> {
                        actions.headsetButton()
                        true
                    }
                    EndRequest.Leave -> {
                        actions.leave()
                        false
                    }
                }

            override fun onMuted(muted: Boolean) = actions.systemMuted(muted)

            override fun onOutputs(state: OutputState?) {
                when {
                    state != null -> {
                        devices.stop()
                        outputState.value = state
                    }
                    // The session goes on without a call: its outputs are the phone's devices.
                    shown != null -> devices.start()
                }
            }
        },
    )

    /** Where the session's voice is heard and can be moved to; empty while there is no session. */
    val outputs: AudioOutputs = object : AudioOutputs {
        override val state: StateFlow<OutputState> = outputState.asStateFlow()

        override fun select(id: String) {
            // Asked for from any thread; the call and the devices belong to the main thread.
            scope.launch {
                telecom.select(id)
                devices.select(id)
            }
        }
    }

    /** The session the service and the notification show; kept until the service has stopped. */
    private var shown: CallInfo? = null
    private var startedAtMillis = 0L

    /** The service while it is in the foreground, and the start it last took, which [end] stops. */
    private var service: CallSessionService? = null
    private var serviceStartId = 0
    private val serviceRunning get() = service != null
    private var serviceTypes = 0
    private var held = false

    private val modeListener = AudioManager.OnModeChangedListener { mode ->
        val inPhoneCall = mode == AudioManager.MODE_IN_CALL
        onInterruption(InterruptionEvent.PhoneCall(inPhoneCall))
        // The system leaves the session's call on hold when the phone call is over (seen on
        // Android 17); it has to be taken off hold from here.
        if (!inPhoneCall && held) telecom.resume()
    }

    init {
        active = this
        createCallChannel(this.context)
        scope.launch { info.collect(::follow) }
    }

    /**
     * The app is on screen: a service that could not be started before is started now, and one
     * that runs without the microphone type gets it once the microphone is allowed. The
     * notification is shown again in case the user has just allowed notifications.
     */
    fun onAppVisible() {
        val current = shown ?: return
        if (!serviceRunning || serviceTypes != wantedTypes()) startService() else post(current)
    }

    /** Whether the phone only rings for an incoming call at this moment. */
    fun ringing(): Boolean = audioManager.mode == AudioManager.MODE_RINGTONE

    private fun follow(next: CallInfo?) {
        val step = serviceStep(serviceRunning, shown, next)
        if (shown == null && next != null) begin(next)
        if (next != null) shown = next
        when (step) {
            ServiceStep.Start -> startService()
            ServiceStep.Update -> next?.let(::post)
            ServiceStep.Stop -> end()
            ServiceStep.None -> Unit
        }
    }

    private fun begin(first: CallInfo) {
        startedAtMillis = System.currentTimeMillis()
        telecom.start(first.title)
        audioManager.addOnModeChangedListener(context.mainExecutor, modeListener)
    }

    private fun end() {
        audioManager.removeOnModeChangedListener(modeListener)
        telecom.end()
        devices.stop()
        outputState.value = OutputState()
        // Never stopped from outside: a service that was started but is not in the foreground yet
        // would end the app. A service still on its way stops itself once it finds no session.
        service?.leave(serviceStartId)
        service = null
        shown = null
        held = false
        onInterruption(InterruptionEvent.SessionEnded)
    }

    private fun startService() {
        try {
            context.startForegroundService(Intent(context, CallSessionService::class.java))
        } catch (refused: IllegalStateException) {
            // ForegroundServiceStartNotAllowedException: the app is not on screen.
            log("the voice session's service could not be started now: ${refused.javaClass.simpleName}")
        }
    }

    /**
     * Called by the service for each start: makes it a foreground service with the notification.
     * The system refuses the microphone type for a service started from the background, so the
     * service is then tried without it; the session goes on without the microphone in the
     * background, and [onAppVisible] adds it again.
     */
    internal fun promote(service: CallSessionService, startId: Int): Boolean {
        val current = shown ?: return false
        val notification = notification(current)
        val types = listOf(wantedTypes(), ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL).distinct()
            .firstOrNull { service.enterForeground(notification, it, log) }
        this.service = service.takeIf { types != null }
        serviceStartId = startId
        serviceTypes = types ?: 0
        return types != null
    }

    internal fun serviceDestroyed() {
        service = null
    }

    private fun post(current: CallInfo) {
        if (serviceRunning) notifications.notify(CALL_NOTIFICATION_ID, notification(current))
    }

    private fun notification(current: CallInfo) = callNotification(context, current, startedAtMillis, content)

    private fun wantedTypes(): Int = foregroundServiceTypes(
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED,
    )

    internal companion object {
        /**
         * The one session of the process, for the service and the notification's buttons. It
         * only holds the application's context, which lives as long as the process anyway.
         */
        @SuppressLint("StaticFieldLeak")
        @Volatile
        var active: CallSession? = null
            // Settable for the tests, which play a new process where no session exists yet.
            internal set
    }
}

/**
 * The foreground service of a voice session. It does nothing itself: its existence, with the
 * call notification, is what tells the system to keep the app and its audio running. It is
 * not restarted after the system ended the app; the next start tells the user instead.
 */
internal class CallSessionService : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (CallSession.active?.promote(this, startId) != true) {
            // Started with startForegroundService: the system ends the whole app when such a
            // service stops before it was in the foreground, so it goes there for a moment, also
            // when the session has already ended or this is a new process without one.
            createCallChannel(this)
            enterForeground(placeholderNotification(this), ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL) {
                Log.w(LOG_TAG, it)
            }
            leave(startId)
        }
        return START_NOT_STICKY
    }

    /** Whether the system took the service into the foreground with [types]. */
    fun enterForeground(notification: Notification, types: Int, log: (String) -> Unit): Boolean = try {
        startForeground(CALL_NOTIFICATION_ID, notification, types)
        true
    } catch (refused: RuntimeException) {
        // SecurityException for a type the app may not use now, and
        // ForegroundServiceStartNotAllowedException while it may not start one at all.
        log("the voice session's service was refused: ${refused.javaClass.simpleName}")
        false
    }

    /**
     * Leaves the foreground and stops, unless a later start is still on its way: that one has to
     * reach the foreground first and stops the service then.
     */
    fun leave(startId: Int) {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    override fun onDestroy() {
        CallSession.active?.serviceDestroyed()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private companion object {
        const val LOG_TAG = "Mumcord"
    }
}
