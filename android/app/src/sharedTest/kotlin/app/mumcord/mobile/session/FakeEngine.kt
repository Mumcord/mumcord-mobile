// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.FileChip
import app.mumcord.mobile.bridge.FileChipState
import app.mumcord.mobile.bridge.FileSharingUnavailable
import app.mumcord.mobile.bridge.ActivityEntry
import app.mumcord.mobile.bridge.AppSettings
import app.mumcord.mobile.bridge.ContentFilterSettings
import app.mumcord.mobile.bridge.AudioEndpoints
import app.mumcord.mobile.bridge.BanInput
import app.mumcord.mobile.bridge.BanResult
import app.mumcord.mobile.bridge.CameraCapture
import app.mumcord.mobile.bridge.CameraProblem
import app.mumcord.mobile.bridge.CaptureFailure
import app.mumcord.mobile.bridge.OwnCamera
import app.mumcord.mobile.bridge.OwnCameraState
import app.mumcord.mobile.bridge.BanTarget
import app.mumcord.mobile.bridge.Profile
import app.mumcord.mobile.bridge.ServerInfo
import app.mumcord.mobile.bridge.AudioWanted
import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.BlockedPerson
import app.mumcord.mobile.bridge.ChatId
import app.mumcord.mobile.bridge.ChatLimits
import app.mumcord.mobile.bridge.ChatMessage
import app.mumcord.mobile.bridge.ChatNotification
import app.mumcord.mobile.bridge.ChatPage
import app.mumcord.mobile.bridge.ChatUnread
import app.mumcord.mobile.bridge.ContentBlock
import app.mumcord.mobile.bridge.EditOffer
import app.mumcord.mobile.bridge.Conversation
import app.mumcord.mobile.bridge.GifFavourite
import app.mumcord.mobile.bridge.ImageData
import app.mumcord.mobile.bridge.LinkPreview
import app.mumcord.mobile.bridge.ImageRef
import app.mumcord.mobile.bridge.MentionCandidate
import app.mumcord.mobile.bridge.MessageContent
import app.mumcord.mobile.bridge.MessageRequest
import app.mumcord.mobile.bridge.MessageRequests
import app.mumcord.mobile.bridge.NotificationKind
import app.mumcord.mobile.bridge.PrivateMessageRule
import app.mumcord.mobile.bridge.PrivateMessageSettings
import app.mumcord.mobile.bridge.ReplyQuote
import app.mumcord.mobile.bridge.SentChatRequest
import app.mumcord.mobile.bridge.Theme
import app.mumcord.mobile.bridge.ThemeCodeException
import app.mumcord.mobile.bridge.ThemeCodePreview
import app.mumcord.mobile.bridge.ThemeColors
import app.mumcord.mobile.bridge.ThemeMode
import app.mumcord.mobile.bridge.ThemeSettings
import app.mumcord.mobile.bridge.ThemeShare
import app.mumcord.mobile.bridge.ThemeTokens
import app.mumcord.mobile.bridge.ThemeVariant
import app.mumcord.mobile.bridge.EchoCancellation
import app.mumcord.mobile.bridge.VoiceSettings
import app.mumcord.mobile.bridge.ActiveAudioProfile
import app.mumcord.mobile.bridge.ChannelAudioProfile
import app.mumcord.mobile.bridge.NoiseSuppression
import app.mumcord.mobile.bridge.VoiceLink
import app.mumcord.mobile.bridge.VoiceQualityChange
import app.mumcord.mobile.bridge.VoiceQualitySettings
import app.mumcord.mobile.bridge.WhisperTarget
import app.mumcord.mobile.bridge.ChannelPasswordState
import app.mumcord.mobile.bridge.Person
import app.mumcord.mobile.bridge.BridgeException
import app.mumcord.mobile.bridge.BridgeSnapshot
import app.mumcord.mobile.bridge.CertificatePrompt
import app.mumcord.mobile.bridge.ConnectRequest
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.EngineListener
import app.mumcord.mobile.bridge.MumcordEngineInterface
import app.mumcord.mobile.bridge.PasswordInput
import app.mumcord.mobile.bridge.PendingChange
import app.mumcord.mobile.bridge.PendingChangeKind
import app.mumcord.mobile.bridge.PendingChangeState
import app.mumcord.mobile.bridge.SavedServer
import app.mumcord.mobile.bridge.ServerInput
import app.mumcord.mobile.bridge.ServerPing
import app.mumcord.mobile.bridge.Stream
import app.mumcord.mobile.bridge.StreamKind
import app.mumcord.mobile.bridge.StreamPath
import app.mumcord.mobile.bridge.StreamUnreachable
import app.mumcord.mobile.bridge.StreamWatch
import app.mumcord.mobile.bridge.VideoSink
import app.mumcord.mobile.bridge.DefaultOutput
import app.mumcord.mobile.bridge.DirectConnections
import app.mumcord.mobile.bridge.Identity
import app.mumcord.mobile.bridge.MobileSettings
import app.mumcord.mobile.bridge.PublicServer
import app.mumcord.mobile.bridge.PublicServerPage
import app.mumcord.mobile.bridge.PublicServerQuery
import app.mumcord.mobile.bridge.TransferScan
import app.mumcord.mobile.bridge.EmojiInfo
import app.mumcord.mobile.bridge.EmojiPicks
import app.mumcord.mobile.bridge.Reaction
import app.mumcord.mobile.bridge.Reactor
import app.mumcord.mobile.bridge.ServerState
import app.mumcord.mobile.bridge.TalkMode
import kotlinx.coroutines.CompletableDeferred
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/** The phone settings of a fresh installation, which a [FakeEngine] starts with. */
/** The identity a phone has after its first start; a fingerprint has 40 hex digits. */
val FAKE_IDENTITY = Identity(
    id = 1,
    label = "Lea",
    commonName = "Lea",
    fingerprint = "4fa91c7ed208b36a".padEnd(40, '5'),
    createdMs = 0,
    isDefault = true,
    serverIds = emptyList(),
)

/** The name inside every identity file of the fake. */
const val IMPORTED_NAME = "Imported"

/** The shared settings of a fresh engine: everything on, history kept, the phone's language. */
val FAKE_APP_SETTINGS = AppSettings(
    language = null,
    linkPreviews = true,
    historyMaxAgeDays = null,
    notifyPrivateMessages = true,
    notifyMentions = true,
    directConnections = DirectConnections.ASK,
)

val FAKE_MOBILE_SETTINGS = MobileSettings(
    talkModeChosen = false,
    defaultOutput = DefaultOutput.ASK,
    mobileDataAutoplayStreams = false,
    mobileDataLoadMedia = true,
    mobileDataReducedVoice = false,
    idleDisconnect = false,
    notifySenderOnly = false,
    updateCheck = true,
)

/** The one built-in theme of the fake, with Mumcord's key colours. */
val FAKE_THEME = Theme(
    id = "preset:mumcord",
    name = "Mumcord",
    builtIn = true,
    dark = ThemeColors(
        background = "#1a1342",
        surface = "#231b55",
        text = "#f6f0e8",
        accent = "#a78bff",
        talking = "#3ee39e",
        warning = "#fbbf24",
        error = "#ff8f8f",
    ),
    light = ThemeColors(
        background = "#ffffff",
        surface = "#eee9f8",
        text = "#17113a",
        accent = "#6a40e0",
        talking = "#15803d",
        warning = "#7f4d00",
        error = "#b01c1c",
    ),
)

/** The only text the fake reads as a theme code. */
const val FAKE_THEME_CODE = "mct1.fake"

/** Tokens made of the key colours only: enough for screens that need some colours. */
private fun fakeTokens(themeId: String, variant: ThemeVariant): ThemeTokens {
    val colors = if (variant == ThemeVariant.DARK) FAKE_THEME.dark else FAKE_THEME.light
    return ThemeTokens(
        themeId = themeId,
        variant = variant,
        base = variant,
        bgServers = colors.background,
        bgSidebar = colors.background,
        bgChat = colors.background,
        bgElevated = colors.surface,
        bgHover = colors.surface,
        bgSelected = colors.surface,
        text = colors.text,
        textSecondary = colors.text,
        textMuted = colors.text,
        accent = colors.accent,
        onAccent = colors.background,
        accentText = colors.accent,
        success = colors.talking,
        warning = colors.warning,
        danger = colors.error,
        localMuted = colors.error,
        talking = colors.talking,
        accentStop1 = colors.accent,
        accentStop2 = colors.accent,
        accentStop3 = colors.accent,
        primaryBg = colors.accent,
        primaryText = colors.background,
        border = colors.surface,
        borderStrong = colors.text,
        focus = colors.accent,
    )
}

/** One call of [FakeEngine.connectServer]. */
data class ConnectCall(val serverId: Long, val password: String?, val channelPath: List<String>)

/**
 * Stands in for the engine and behaves like it: it keeps a server list, answers pings from
 * [pings], and along the connect flow asks the certificate question (when [prompt] is set),
 * delivers [server] once trusted, and reports every end of a connection as an event.
 * [talkMode] is the saved talk mode it starts with.
 */
class FakeEngine(
    private val listener: EngineListener,
    private val server: ServerState,
    private val prompt: CertificatePrompt? = null,
    servers: List<SavedServer> = emptyList(),
    talkMode: TalkMode = TalkMode.VOICE_ACTIVITY,
    identities: List<Identity> = listOf(FAKE_IDENTITY),
) : MumcordEngineInterface {
    val connectCalls = CopyOnWriteArrayList<ConnectCall>()

    // Chat state the tests fill and read. Messages are kept oldest first.
    val messages = ConcurrentHashMap<ChatId, MutableList<ChatMessage>>()
    val unread = ConcurrentHashMap<ChatId, UInt>()
    val gifFavourites = CopyOnWriteArrayList<GifFavourite>()
    val conversations = CopyOnWriteArrayList<Conversation>()
    val incomingRequests = CopyOnWriteArrayList<MessageRequest>()
    val sentRequests = CopyOnWriteArrayList<SentChatRequest>()
    val blocked = CopyOnWriteArrayList<BlockedPerson>()
    val mentionNames = CopyOnWriteArrayList<MentionCandidate>()
    val chatImages = ConcurrentHashMap<Pair<String, String>, ImageData>()
    val remoteImages = ConcurrentHashMap<String, ImageData>()
    val linkPreviews = ConcurrentHashMap<String, LinkPreview>()
    val dismissedPreviews = CopyOnWriteArrayList<Pair<String, String>>()
    var previewCacheBytes: ULong = 0u
    val openChatCalls = CopyOnWriteArrayList<ChatId?>()
    val markReadCalls = CopyOnWriteArrayList<ChatId>()

    /** When set, reading a page of a chat fails with it. */
    @Volatile
    var pageFailure: BridgeException? = null

    /** When set, sending anything to a chat fails with it. */
    @Volatile
    var sendFailure: BridgeException? = null

    /** When set, editing or deleting a message fails with it. */
    @Volatile
    var changeFailure: BridgeException? = null

    /**
     * The server is not reached: an edit or a deletion is shown at once, but waits as a change
     * that was not sent until [retryMessageChange] is called with this off again.
     */
    @Volatile
    var changesWait: Boolean = false

    /** What the clock says when a message is edited. */
    @Volatile
    var editedAtMs: Long = 1_000

    // What a message showed before an edit that was not sent, for "Discard edit".
    private val beforePendingEdit = ConcurrentHashMap<String, ChatMessage>()

    /** When own messages say they were sent. */
    @Volatile
    var ownSentAtMs: Long = 0

    @Volatile var openChat: ChatId? = null
        private set
    @Volatile var limits = ChatLimits(text = 5000u, image = 131072u, allowHtml = true)
    @Volatile var privateMessageSettings = PrivateMessageSettings(PrivateMessageRule.EVERYONE, false)

    /** The certificates of people who have one: their private chat is stored, by this hash. */
    val certificates = ConcurrentHashMap<UInt, String>()

    /** When set, a chat request fails with it. */
    @Volatile
    var chatRequestFailure: BridgeException? = null

    /** When set, blocking a person fails with it. */
    @Volatile
    var blockFailure: BridgeException? = null
    val chatRequestCalls = CopyOnWriteArrayList<Pair<UInt, String?>>()
    private var nextBlockId = 1L
    private var nextMessageId = 1
    val certificateAnswers = CopyOnWriteArrayList<Pair<String, Boolean>>()
    val serverInputs = CopyOnWriteArrayList<ServerInput>()
    val pingRequests = CopyOnWriteArrayList<Long>()
    var disconnects = 0
        private set
    var reconnectNowCalls = 0
        private set

    /** What each server answers to a ping; a server without an entry does not answer. */
    val pings = ConcurrentHashMap<Long, ServerPing>()

    /** Thrown by the next [connectServer] instead of connecting. */
    @Volatile
    var connectFailure: BridgeException? = null

    /** Thrown by the next [addServer] or [updateServer]. */
    @Volatile
    var saveFailure: BridgeException? = null

    /** Thrown by the next [setTalkMode]. */
    @Volatile
    var talkModeFailure: BridgeException? = null

    /** When set, the server refuses every connection without exactly this password. */
    @Volatile
    var requiredPassword: String? = null

    /** Channels that only let in who joins with exactly this password. */
    val channelPasswords = ConcurrentHashMap<UInt, String>()

    /** Channels the server refuses to let the user into. */
    val deniedChannels: MutableSet<UInt> = ConcurrentHashMap.newKeySet()
    val joinCalls = CopyOnWriteArrayList<Pair<UInt, String?>>()
    val volumeCalls = CopyOnWriteArrayList<Pair<UInt, Int>>()
    private val people = ConcurrentHashMap(server.people.associateBy { it.session })

    @Volatile
    var talkMode = talkMode
        private set

    @Volatile
    private var connection: ConnectionState = ConnectionState.Disconnected(null)

    @Volatile
    private var connectedServerId: Long? = null

    private val savedServers = CopyOnWriteArrayList(servers)
    private var nextServerId = (servers.maxOfOrNull { it.id } ?: 0L) + 1

    fun emit(event: BridgeEvent) {
        if (event is BridgeEvent.ConnectionChanged) {
            connection = event.state
            if (event.state is ConnectionState.Disconnected) connectedServerId = null
        }
        listener.onEvent(event)
    }

    override suspend fun connectServer(serverId: Long, password: String?, channelPath: List<String>) {
        connectFailure?.let {
            connectFailure = null
            throw it
        }
        if (savedServers.none { it.id == serverId }) throw BridgeException.NotFound("no server $serverId")
        if (connection !is ConnectionState.Disconnected) throw BridgeException.InvalidInput("already connected")
        connectCalls += ConnectCall(serverId, password, channelPath)
        connectedServerId = serverId
        emit(BridgeEvent.ConnectionChanged(ConnectionState.Connecting))
        when {
            requiredPassword != null && password != requiredPassword -> emit(
                BridgeEvent.ConnectionChanged(
                    ConnectionState.Disconnected(BridgeException.WrongPassword("wrong password")),
                ),
            )
            prompt != null -> emit(BridgeEvent.CertificatePromptRequired(prompt))
            else -> finishConnecting()
        }
    }

    // The call of the first slice, which the app no longer uses.
    override suspend fun connect(request: ConnectRequest): Unit =
        throw BridgeException.Internal("connect is not used by the app")

    override suspend fun answerCertificatePrompt(fingerprint: String, trust: Boolean) {
        certificateAnswers += fingerprint to trust
        if (trust) {
            finishConnecting()
        } else {
            emit(
                BridgeEvent.ConnectionChanged(
                    ConnectionState.Disconnected(BridgeException.CertificateRejected("rejected")),
                ),
            )
        }
    }

    override suspend fun disconnect() {
        disconnects++
        emit(BridgeEvent.ConnectionChanged(ConnectionState.Disconnected(null)))
    }

    override suspend fun reconnectNow() {
        if (connectedServerId == null) throw BridgeException.NotConnected("not connected")
        reconnectNowCalls++
    }

    override fun snapshot(): BridgeSnapshot =
        BridgeSnapshot(
            servers = savedServers.toList(),
            connection = connection,
            connectedServerId = connectedServerId,
            certificatePrompt = null,
            server = null,
            audio = AudioWanted(false, false),
            chatUnread = unread.map { (chat, count) -> ChatUnread(chat, count) },
            openChat = openChat,
            whispering = false,
            identities = identities.toList(),
            mobileSettings = mobileSettings,
        )

    override suspend fun addServer(input: ServerInput): SavedServer {
        failSaveOnce()
        serverInputs += input
        return input.toSaved(nextServerId++, hadPassword = false).also {
            savedServers += it
            emit(BridgeEvent.ServersChanged(savedServers.toList()))
        }
    }

    override suspend fun updateServer(serverId: Long, input: ServerInput): SavedServer {
        failSaveOnce()
        val index = savedServers.indexOfFirst { it.id == serverId }
        if (index < 0) throw BridgeException.NotFound("no server $serverId")
        serverInputs += input
        return input.toSaved(serverId, hadPassword = savedServers[index].hasPassword).also {
            savedServers[index] = it
            emit(BridgeEvent.ServersChanged(savedServers.toList()))
        }
    }

    private fun failSaveOnce() {
        saveFailure?.let {
            saveFailure = null
            throw it
        }
    }

    override suspend fun removeServer(serverId: Long) {
        if (!savedServers.removeIf { it.id == serverId }) throw BridgeException.NotFound("no server $serverId")
        emit(BridgeEvent.ServersChanged(savedServers.toList()))
    }

    override suspend fun reorderServers(serverIds: List<Long>) {
        val byId = savedServers.associateBy { it.id }
        savedServers.clear()
        savedServers += serverIds.mapNotNull { byId[it] }
        emit(BridgeEvent.ServersChanged(savedServers.toList()))
    }

    override suspend fun pingServer(serverId: Long, refresh: Boolean): ServerPing? {
        pingRequests += serverId
        return pings[serverId]
    }

    override suspend fun joinChannel(channelId: UInt, password: String?) {
        joinCalls += channelId to password
        val needed = channelPasswords[channelId]
        when {
            channelId in deniedChannels -> emit(BridgeEvent.ActionDenied(channelId, "Permission denied."))
            needed != null && password == null ->
                emit(BridgeEvent.ChannelPasswordChanged(channelId, ChannelPasswordState.REQUIRED))
            needed != null && password != needed ->
                emit(BridgeEvent.ChannelPasswordChanged(channelId, ChannelPasswordState.WRONG))
            else -> {
                if (password != null) emit(BridgeEvent.ChannelPasswordChanged(channelId, ChannelPasswordState.ENDED))
                change(server.selfSession) { it.copy(channelId = channelId) }
            }
        }
    }

    override suspend fun setPersonVolume(session: UInt, percent: UShort) {
        volumeCalls += session to percent.toInt()
        change(session) { it.copy(localVolume = percent) }
    }

    override suspend fun setPersonLocalMute(session: UInt, muted: Boolean) {
        change(session) { it.copy(locallyMuted = muted) }
    }

    /** Changes a person and reports it, as the engine does. */
    fun change(session: UInt, change: (Person) -> Person) {
        val person = people[session] ?: return
        change(person).also {
            people[session] = it
            emit(BridgeEvent.PersonChanged(it))
        }
    }

    override suspend fun talkMode(): TalkMode = talkMode

    override suspend fun setTalkMode(mode: TalkMode) {
        talkModeFailure?.let {
            talkModeFailure = null
            throw it
        }
        val left = talkMode == TalkMode.CONTINUOUS && mode != TalkMode.CONTINUOUS
        talkMode = mode
        if (connectedServerId != null && (left || mode == TalkMode.CONTINUOUS)) {
            change(server.selfSession) { if (left) it.copy(talking = false) else it.alwaysOn() }
        }
    }

    /**
     * In "Always on" the engine sends the microphone all the time and reports the user as
     * talking until they mute themselves. In the other modes the user talks when a test says so.
     */
    private fun Person.alwaysOn(): Person =
        if (talkMode == TalkMode.CONTINUOUS) copy(talking = !selfMuted) else this

    @Volatile
    var pushToTalkPressed = false
        private set

    @Volatile
    var selfMuted = false
        private set

    @Volatile
    var selfDeafened = false
        private set

    @Volatile
    var noiseSuppression = NoiseSuppression.STANDARD
        private set

    /** Settings → Voice: Music quality, low-latency mode and the bitrate cap. */
    @Volatile
    var voiceQuality = VoiceQualitySettings(musicQuality = false, lowLatency = false, bitrateKbps = 96u)
        private set

    /** The highest bitrate of the server; null as without voice. */
    @Volatile
    var bitrateMaxKbps: UInt? = 128u

    /** The audio profiles of the channels, saved by the sheet. */
    val channelAudioProfiles = ConcurrentHashMap<UInt, ChannelAudioProfile>()

    /** The live figures [voiceLink] answers with. */
    @Volatile
    var link: VoiceLink? = VoiceLink(
        pingMs = 24u,
        lossPermille = 0u,
        sendBitrateKbps = 72u,
        serverLimitKbps = 128u,
        bandwidthKbps = 87u,
        bandwidthPermille = 678u,
    )

    @Volatile
    var autoGain = false
        private set

    @Volatile
    var bitrateLimitKbps: UInt? = null
        private set

    /** The engine does not keep the limit across a restart. */
    fun forgetBitrateLimit() {
        bitrateLimitKbps = null
    }

    /** The target of the running whisper, or null when none runs. */
    @Volatile
    var whisperTarget: WhisperTarget? = null
        private set

    override fun audioEndpoints(): AudioEndpoints = AudioEndpoints(capture = 0uL, playback = 0uL)

    // ----- streams -----
    // The tests set the streams with [showStreams]; a watch goes to Connecting and then to
    // [watchOutcome], after the direct connection question when [asksDirectConnections].

    private val streams = CopyOnWriteArrayList<Stream>()
    val watchCalls = CopyOnWriteArrayList<Pair<UInt, StreamKind>>()
    val stopCalls = CopyOnWriteArrayList<Pair<UInt, StreamKind>>()
    val directAnswers = CopyOnWriteArrayList<Boolean>()

    @Volatile
    var watchOutcome: StreamWatch = StreamWatch.Watching(StreamPath.DIRECT)

    @Volatile
    var asksDirectConnections = false

    @Volatile
    var lastVideoSink: VideoSink? = null

    /** Replaces the streams of the user's channel, as the bridge reports them. */
    fun showStreams(list: List<Stream>) {
        streams.clear()
        streams.addAll(list)
        emitStreams()
    }

    fun currentStreams(): List<Stream> = streams.toList()

    private fun emitStreams() = emit(BridgeEvent.StreamsChanged(streams.toList()))

    private fun changeStream(session: UInt, kind: StreamKind, change: (Stream) -> Stream) {
        val index = streams.indexOfFirst { it.session == session && it.kind == kind }
        if (index < 0) throw BridgeException.NotFound("no such stream")
        streams[index] = change(streams[index])
        emitStreams()
    }

    override suspend fun watchStream(session: UInt, kind: StreamKind) {
        watchCalls += session to kind
        changeStream(session, kind) { it.copy(watch = StreamWatch.Connecting) }
        if (asksDirectConnections && directAnswers.isEmpty()) {
            emit(BridgeEvent.DirectConnectionsQuestion)
            return
        }
        changeStream(session, kind) { it.copy(watch = watchOutcome) }
    }

    override suspend fun stopWatchingStream(session: UInt, kind: StreamKind) {
        stopCalls += session to kind
        changeStream(session, kind) { it.copy(watch = StreamWatch.Idle) }
    }

    override suspend fun setStreamVolume(session: UInt, percent: UShort) {
        streams.filter { it.session == session }.forEach { stream ->
            changeStream(session, stream.kind) { it.copy(volume = percent) }
        }
    }

    override fun setVideoSink(sink: VideoSink?) {
        lastVideoSink = sink
    }

    override fun videoHandle(): ULong = 0uL

    // ----- own camera -----
    // Opening starts the app's camera and shows the preview; starting shares it, or fails with
    // [cameraStartProblem]; stopping stops the app's camera.

    @Volatile
    var appCamera: CameraCapture? = null

    @Volatile
    var cameraStartProblem: CameraProblem? = null

    @Volatile
    var cameraViewers: UInt = 0u

    val captureFailures = CopyOnWriteArrayList<CaptureFailure>()

    /** The own camera's state as last reported. */
    @Volatile
    var ownCameraState: OwnCameraState = OwnCameraState.OFF
        private set

    /** Whether viewers were last told that the camera is paused. */
    @Volatile
    var cameraPaused = false
        private set

    private fun emitCamera(state: OwnCameraState, problem: CameraProblem? = null) {
        ownCameraState = state
        if (state == OwnCameraState.OFF) cameraPaused = false
        val viewers = if (state == OwnCameraState.SHARING) cameraViewers else 0u
        emit(BridgeEvent.OwnCameraChanged(OwnCamera(state, problem, viewers, cameraPaused)))
    }

    override fun setCameraCapture(capture: CameraCapture?) {
        appCamera = capture
    }

    override fun cameraHandle(): ULong = 0uL

    override suspend fun openCameraPreview() {
        val capture = appCamera ?: throw BridgeException.Internal("camera not shared: no-camera")
        capture.start()
        emitCamera(OwnCameraState.PREVIEW)
    }

    override suspend fun startCameraSharing() {
        emitCamera(OwnCameraState.STARTING)
        val problem = cameraStartProblem
        if (problem != null) {
            emitCamera(OwnCameraState.PREVIEW, problem)
            throw BridgeException.Internal("camera not shared")
        }
        emitCamera(OwnCameraState.SHARING)
    }

    override suspend fun stopCamera() {
        appCamera?.stop()
        emitCamera(OwnCameraState.OFF)
    }

    override fun setCameraPaused(paused: Boolean) {
        if (ownCameraState == OwnCameraState.OFF || cameraPaused == paused) return
        cameraPaused = paused
        emitCamera(ownCameraState)
    }

    override fun cameraCaptureFailed(failure: CaptureFailure) {
        captureFailures += failure
        appCamera?.stop()
        emitCamera(OwnCameraState.OFF, CameraProblem.CAMERA_FAILED)
    }

    /** The engine reports a new number of people who get the camera. */
    fun watchCamera(viewers: UInt) {
        cameraViewers = viewers
        emitCamera(OwnCameraState.SHARING)
    }

    /** The answer is saved as the setting and lets the watches that waited for it go on. */
    override suspend fun answerDirectConnections(allow: Boolean) {
        directAnswers += allow
        setAppSettings(appSettings.copy(directConnections = if (allow) DirectConnections.ALLOWED else DirectConnections.REFUSED))
        streams.filter { it.watch == StreamWatch.Connecting }.forEach { stream ->
            changeStream(stream.session, stream.kind) {
                it.copy(watch = if (allow) watchOutcome else StreamWatch.Unreachable(StreamUnreachable.DIRECT_CONNECTIONS_DECLINED))
            }
        }
    }

    /** Every press (true) and release (false) of the hold-to-talk button, in order. */
    val pushToTalkCalls = CopyOnWriteArrayList<Boolean>()

    override fun setPushToTalkPressed(pressed: Boolean) {
        pushToTalkCalls += pressed
        pushToTalkPressed = pressed
    }

    // Unmuting also ends a deafen, as in Mumble.
    override suspend fun setSelfMute(muted: Boolean) {
        selfMuted = muted
        if (!muted) selfDeafened = false
        change(server.selfSession) { it.copy(selfMuted = muted, selfDeafened = it.selfDeafened && muted).alwaysOn() }
    }

    // Deafening also mutes, as in Mumble.
    override suspend fun setSelfDeaf(deafened: Boolean) {
        selfDeafened = deafened
        if (deafened) selfMuted = true
        change(server.selfSession) {
            it.copy(selfDeafened = deafened, selfMuted = it.selfMuted || deafened).alwaysOn()
        }
    }

    override suspend fun voiceSettings(): VoiceSettings {
        val active = activeAudioProfile()
        val effective = active?.profile?.let { profile ->
            VoiceQualitySettings(
                musicQuality = profile.musicQuality ?: voiceQuality.musicQuality,
                lowLatency = profile.lowLatency ?: voiceQuality.lowLatency,
                bitrateKbps = profile.bitrateKbps ?: voiceQuality.bitrateKbps,
            )
        } ?: voiceQuality
        return VoiceSettings(
            talkMode = talkMode,
            noiseSuppression = noiseSuppression,
            autoGain = autoGain,
            echoCancellation = EchoCancellation.SYSTEM,
            bitrateLimitKbps = bitrateLimitKbps,
            quality = voiceQuality,
            effectiveQuality = effective,
            activeProfile = active,
            bitrateMaxKbps = bitrateMaxKbps,
        )
    }

    /** The profile of the channel the user is in, as the engine applies it. */
    private fun activeAudioProfile(): ActiveAudioProfile? {
        val channel = people[server.selfSession]?.channelId ?: return null
        return channelAudioProfiles[channel]?.let { ActiveAudioProfile(channel, it) }
    }

    override suspend fun setNoiseSuppression(level: NoiseSuppression) {
        noiseSuppression = level
    }

    override suspend fun setVoiceQuality(change: VoiceQualityChange) {
        voiceQuality = when (change) {
            is VoiceQualityChange.Bitrate -> voiceQuality.copy(bitrateKbps = change.kbps)
            is VoiceQualityChange.MusicQuality -> voiceQuality.copy(musicQuality = change.on)
            is VoiceQualityChange.LowLatency -> voiceQuality.copy(lowLatency = change.on)
        }
    }

    override suspend fun adjustVoiceQuality(change: VoiceQualityChange) {
        val active = activeAudioProfile()
        val profile = active?.profile
        val routed = when {
            profile == null -> null
            change is VoiceQualityChange.Bitrate && profile.bitrateKbps != null -> profile.copy(bitrateKbps = change.kbps ?: 510u)
            change is VoiceQualityChange.MusicQuality && profile.musicQuality != null -> profile.copy(musicQuality = change.on)
            change is VoiceQualityChange.LowLatency && profile.lowLatency != null -> profile.copy(lowLatency = change.on)
            else -> null
        }
        if (active != null && routed != null) channelAudioProfiles[active.channelId] = routed else setVoiceQuality(change)
    }

    override suspend fun channelAudioProfile(channelId: UInt): ChannelAudioProfile? = channelAudioProfiles[channelId]

    override suspend fun setChannelAudioProfile(channelId: UInt, profile: ChannelAudioProfile?) {
        if (profile == null) channelAudioProfiles.remove(channelId) else channelAudioProfiles[channelId] = profile
        listener.onEvent(BridgeEvent.VoiceSettingsChanged)
    }

    override suspend fun voiceLink(): VoiceLink? = link

    override suspend fun setAutoGain(on: Boolean) {
        autoGain = on
    }

    override fun setBitrateLimitKbps(kbps: UInt?) {
        bitrateLimitKbps = kbps
    }

    /** Thrown by the next [startWhisper]. */
    @Volatile
    var whisperFailure: BridgeException? = null

    /** Every whisper that started (its target) and ended (null), in order. */
    val whisperCalls = CopyOnWriteArrayList<WhisperTarget?>()

    override suspend fun startWhisper(target: WhisperTarget) {
        whisperFailure?.let {
            whisperFailure = null
            throw it
        }
        whisperCalls += target
        whisperTarget = target
    }

    override fun stopWhisper() {
        whisperCalls += null
        whisperTarget = null
    }

    private fun ServerInput.toSaved(id: Long, hadPassword: Boolean) = SavedServer(
        id = id,
        name = name.ifEmpty { address },
        address = address,
        port = port,
        username = username,
        hasPassword = when (password) {
            is PasswordInput.Set -> true
            PasswordInput.Clear -> false
            PasswordInput.Keep -> hadPassword
        },
        identityId = identityId,
    )

    override suspend fun chatPage(chat: ChatId, before: String?, limit: UInt): ChatPage {
        pageFailure?.let { throw it }
        val all = messages[chat].orEmpty().toList()
        val end = before?.let { id -> all.indexOfFirst { it.id == id }.takeIf { it >= 0 } } ?: all.size
        val start = maxOf(0, end - limit.toInt())
        return ChatPage(messages = all.subList(start, end).map(::masked), hasMore = start > 0)
    }

    override suspend fun sendMessage(chat: ChatId, text: String, replyTo: ReplyQuote?): ChatMessage {
        sendFailure?.let { throw it }
        val content = MessageContent(reply = replyTo, blocks = listOf(ContentBlock.Paragraph(listOf(span(text)))), truncated = false)
        return appendOwn(chat, content, text)
    }

    override suspend fun editMessage(chat: ChatId, messageId: String, text: String): ChatMessage {
        changeFailure?.let { throw it }
        val message = ownMessage(chat, messageId)
        if (message.deleted) throw BridgeException.InvalidInput("the message is deleted")
        val pictures = message.content.blocks.filterIsInstance<ContentBlock.Image>()
        if (text.isBlank() && pictures.isEmpty()) throw BridgeException.InvalidInput("empty message")
        // Text that says the same as before changes nothing.
        if ((message.edit as? EditOffer.Text)?.text == text) return message
        val words = if (text.isBlank()) emptyList() else listOf(ContentBlock.Paragraph(listOf(span(text))))
        if (changesWait) beforePendingEdit.putIfAbsent(messageId, message)
        return changed(
            message.copy(
                content = message.content.copy(blocks = words + pictures),
                quote = message.quote.copy(snippet = text),
                edit = if (text.isBlank()) EditOffer.NotOffered else EditOffer.Text(text),
                editedAtMs = if (changesWait) message.editedAtMs else editedAtMs,
                pendingChange = PendingChange(PendingChangeKind.EDIT, PendingChangeState.WAITING).takeIf { changesWait },
            ),
        )
    }

    override suspend fun deleteMessage(chat: ChatId, messageId: String): ChatMessage {
        changeFailure?.let { throw it }
        val message = ownMessage(chat, messageId)
        beforePendingEdit.remove(messageId)
        return changed(
            message.copy(
                content = MessageContent(reply = null, blocks = emptyList(), truncated = false),
                quote = message.quote.copy(snippet = ""),
                edit = EditOffer.NotOffered,
                deleted = true,
                pendingChange = PendingChange(PendingChangeKind.DELETE, PendingChangeState.WAITING).takeIf { changesWait },
            ),
        )
    }

    override suspend fun retryMessageChange(chat: ChatId, messageId: String): ChatMessage {
        val message = ownMessage(chat, messageId)
        val pending = message.pendingChange ?: throw BridgeException.NotFound("no pending change")
        if (changesWait) throw BridgeException.NotConnected("not connected")
        beforePendingEdit.remove(messageId)
        return changed(
            message.copy(
                pendingChange = null,
                editedAtMs = if (pending.kind == PendingChangeKind.EDIT) editedAtMs else message.editedAtMs,
            ),
        )
    }

    override suspend fun discardMessageChange(chat: ChatId, messageId: String): ChatMessage {
        val message = ownMessage(chat, messageId)
        if (message.pendingChange?.kind != PendingChangeKind.EDIT) throw BridgeException.InvalidInput("no pending edit")
        return changed(beforePendingEdit.remove(messageId) ?: message.copy(pendingChange = null))
    }

    private fun ownMessage(chat: ChatId, messageId: String): ChatMessage {
        val message = messages[chat].orEmpty().firstOrNull { it.id == messageId }
            ?: throw BridgeException.NotFound("unknown message")
        if (!message.own) throw BridgeException.PermissionDenied("only own messages can be changed")
        return message
    }

    /**
     * A message was edited or deleted, by the user or (called by a test) by its author
     * elsewhere: it takes the place of the stored one and is reported. It is never a new message.
     */
    fun changed(message: ChatMessage): ChatMessage {
        messages[message.chat]?.replaceAll { if (it.id == message.id) message else it }
        conversations.replaceAll { if (it.last.id == message.id) it.copy(last = message) else it }
        emit(BridgeEvent.ChatMessageChanged(message))
        return message
    }

    // ----- reactions -----

    /** The user's name in reactions. */
    var reactorName = "Lea"

    /** Set to make reacting fail. */
    @Volatile
    var reactFailure: BridgeException? = null

    /** Every reaction command, as (message id, emoji, add). */
    val reactCalls = CopyOnWriteArrayList<Triple<String, String, Boolean>>()

    /** The quick row and "Recently used" the picker gets; the desktop's defaults to begin with. */
    var emojiPicks = EmojiPicks(quick = FAKE_EMOJI.take(6), recent = emptyList())

    override suspend fun reactToMessage(messageId: String, emoji: String, add: Boolean): List<Reaction> {
        reactFailure?.let { throw it }
        reactCalls += Triple(messageId, emoji, add)
        val (chat, message) = messages.entries.firstNotNullOfOrNull { (chat, list) ->
            list.firstOrNull { it.id == messageId }?.let { chat to it }
        } ?: throw BridgeException.NotFound("unknown message")
        val others = message.reactions.map { chip ->
            if (chip.emoji != emoji || !chip.own) chip else chip.copy(count = chip.count - 1u, own = false, reactors = chip.reactors.filterNot { it.own })
        }.filter { it.count > 0u }
        val reactions = if (!add) {
            others
        } else if (others.any { it.emoji == emoji }) {
            others.map { if (it.emoji == emoji) it.copy(count = it.count + 1u, own = true, reactors = listOf(Reactor(reactorName, true)) + it.reactors) else it }
        } else {
            others + Reaction(emoji, 1u, true, listOf(Reactor(reactorName, true)), emptyList())
        }
        messages[chat]?.replaceAll { if (it.id == messageId) it.copy(reactions = reactions) else it }
        emit(BridgeEvent.ChatReactionsChanged(messageId, reactions))
        return reactions
    }

    override suspend fun emojiPicks(language: String): EmojiPicks = emojiPicks

    override suspend fun searchEmoji(query: String, language: String, limit: UInt): List<EmojiInfo> =
        FAKE_EMOJI.filter { it.name.contains(query, ignoreCase = true) || it.shortcode.startsWith(query.lowercase()) }

    override suspend fun sendImage(chat: ChatId, bytes: ByteArray, mime: String): ChatMessage {
        sendFailure?.let { throw it }
        val imageId = "image-${nextMessageId}"
        val image = ImageRef.Embedded(imageId, mime, 1u, 1u, bytes.size.toUInt(), false)
        return appendOwn(chat, MessageContent(null, listOf(ContentBlock.Image(image)), false)).also {
            chatImages[it.id to imageId] = ImageData(bytes, mime, 1u, 1u, false)
        }
    }

    // ----- file sharing -----

    /** Why files cannot be shared; null when they can. */
    @Volatile
    var filesUnavailable: FileSharingUnavailable? = null

    /** The chips the app added, by id, with the path of their copy. */
    val fileChips = ConcurrentHashMap<ULong, String>()
    val removedChips = CopyOnWriteArrayList<ULong>()
    val downloads = CopyOnWriteArrayList<String>()
    val cancelledDownloads = CopyOnWriteArrayList<String>()
    val stoppedShares = CopyOnWriteArrayList<String>()
    private var nextChip = 1uL

    /** A test sets the path a downloaded file is at; none means it is gone. */
    val downloadedPaths = ConcurrentHashMap<String, String>()

    override fun fileSharingUnavailable(): FileSharingUnavailable? = filesUnavailable

    override fun fileCopyTarget(name: String): String = "/copies/${nextChip}/$name"

    override fun fileChipAdd(path: String): FileChip {
        val id = nextChip++
        fileChips[id] = path
        return FileChip(id, path.substringAfterLast('/'), 1000uL, FileChipState.Ready)
    }

    override fun fileChipRemove(chipId: ULong) {
        fileChips.remove(chipId)
        removedChips += chipId
    }

    override suspend fun sendFiles(chat: ChatId, chipIds: List<ULong>): List<ChatMessage> {
        sendFailure?.let { throw it }
        return chipIds.mapNotNull { id ->
            val path = fileChips.remove(id) ?: return@mapNotNull null
            emit(BridgeEvent.FileChipChanged(FileChip(id, path.substringAfterLast('/'), 1000uL, FileChipState.Sent)))
            val card = fileCard(shareId = "share-$id", name = path.substringAfterLast('/'), size = 1000, senderName = "Me", own = true)
            appendOwn(chat, messageContent("Me shared a file")).copy(file = card).also { message ->
                messages[chat]?.replaceAll { if (it.id == message.id) message else it }
            }
        }
    }

    override fun fileStopSharing(shareId: String) {
        stoppedShares += shareId
    }

    override suspend fun downloadFile(shareId: String) {
        downloads += shareId
    }

    override fun cancelFileDownload(shareId: String) {
        cancelledDownloads += shareId
    }

    override fun downloadedFilePath(shareId: String): String =
        downloadedPaths[shareId] ?: throw BridgeException.NotFound("the file is no longer on this phone")

    override suspend fun sendGifFavourite(chat: ChatId, url: String): ChatMessage {
        sendFailure?.let { throw it }
        return appendOwn(chat, messageContent(url))
    }

    /**
     * A message of somebody else arrives: it is stored, counted as unread and reported, and a
     * private message or a mention in a chat that is not on screen is worth a notification.
     */
    fun receive(message: ChatMessage) {
        messages.getOrPut(message.chat) { CopyOnWriteArrayList() } += message
        val count = (unread[message.chat] ?: 0u) + 1u
        unread[message.chat] = count
        listConversation(message, message.senderName, message.senderSession)
        emit(BridgeEvent.ChatUnreadChanged(message.chat, count))
        emit(BridgeEvent.ChatMessageReceived(message))
        val kind = when {
            message.chat !is ChatId.Channel -> NotificationKind.PRIVATE_MESSAGE
            message.mentionsMe -> NotificationKind.MENTION
            else -> return
        }
        if (openChat == message.chat) return
        val preview = message.content.blocks.filterIsInstance<ContentBlock.Paragraph>()
            .joinToString(" ") { block -> block.spans.joinToString("") { it.text } }
        emit(BridgeEvent.ChatNotification(ChatNotification(message.chat, kind, message.senderName, preview, message.id)))
    }

    /** Only conversations with people who have a certificate are stored and listed. */
    private fun listConversation(message: ChatMessage, peerName: String?, peerSession: UInt?) {
        val chat = message.chat as? ChatId.Person ?: return
        val known = conversations.firstOrNull { it.chat == chat }
        // Their session while they are on the server, as the bridge looks it up.
        val online = certificates.entries.firstOrNull { it.value == chat.certHash }?.key
        conversations.removeAll { it.chat == message.chat }
        conversations.add(
            0,
            Conversation(
                chat = message.chat,
                peerName = peerName ?: known?.peerName.orEmpty(),
                peerSession = peerSession ?: online ?: known?.peerSession,
                last = message,
                unread = unread[message.chat] ?: 0u,
            ),
        )
    }

    /** Somebody the private message rule holds back wrote or asked for a chat. */
    fun receiveRequest(request: MessageRequest) {
        incomingRequests += request
        emitRequests()
    }

    private fun emitRequests() =
        emit(BridgeEvent.MessageRequestsChanged(MessageRequests(incomingRequests.toList(), sentRequests.toList())))

    override suspend fun chatImage(chat: ChatId, messageId: String, imageId: String): ImageData =
        chatImages[messageId to imageId] ?: error("no image $imageId in message $messageId")

    override suspend fun loadRemoteImage(url: String, loadMedia: Boolean): ImageData? =
        remoteImages[url].takeIf { loadMedia }

    override suspend fun linkPreview(url: String, loadMedia: Boolean): LinkPreview? =
        linkPreviews[url].takeIf { loadMedia }

    override suspend fun dismissLinkPreview(messageId: String, url: String) {
        dismissedPreviews += messageId to url
    }

    override suspend fun clearLinkPreviewCache(): ULong = previewCacheBytes.also { previewCacheBytes = 0u }

    override fun mentionCandidates(query: String, limit: UInt): List<MentionCandidate> =
        mentionNames.filter { it.name.contains(query, ignoreCase = true) }.take(limit.toInt())

    override suspend fun chatLimits(): ChatLimits = limits

    override fun chatWith(session: UInt): ChatId {
        if (people[session] == null) throw BridgeException.NotFound("unknown person")
        return certificates[session]?.let { ChatId.Person(it) } ?: ChatId.Session(session)
    }

    override suspend fun markChatRead(chat: ChatId) {
        markReadCalls += chat
        if (unread.remove(chat) != null) emit(BridgeEvent.ChatUnreadChanged(chat, 0u))
    }

    override fun setOpenChat(chat: ChatId?) {
        openChat = chat
        openChatCalls += chat
    }

    override suspend fun gifFavourites(): List<GifFavourite> = gifFavourites.toList()

    override suspend fun addGifFavourite(url: String) {
        if (gifFavourites.none { it.url == url }) gifFavourites += GifFavourite(url, addedAtMs = 0, lastUsedAtMs = 0)
    }

    override suspend fun removeGifFavourite(url: String) {
        gifFavourites.removeAll { it.url == url }
    }

    override suspend fun privateConversations(): List<Conversation> = conversations.toList()

    override suspend fun messageRequests(): MessageRequests =
        MessageRequests(incoming = incomingRequests.toList(), sent = sentRequests.toList())

    override suspend fun acceptMessageRequest(id: ULong) {
        val request = incomingRequests.firstOrNull { it.id == id } ?: throw BridgeException.NotFound("unknown request")
        incomingRequests.remove(request)
        emitRequests()
        // The held messages arrive as messages of the conversation.
        request.messages.forEach(::receive)
    }

    override suspend fun declineMessageRequest(id: ULong) {
        if (!incomingRequests.removeAll { it.id == id }) throw BridgeException.NotFound("unknown request")
        emitRequests()
    }

    override suspend fun sendChatRequest(session: UInt, note: String?) {
        chatRequestCalls += session to note
        chatRequestFailure?.let { throw it }
        val name = server.people.firstOrNull { it.session == session }?.name.orEmpty()
        sentRequests += SentChatRequest(session, name, accepted = false)
        emitRequests()
    }

    override suspend fun privateMessageSettings(): PrivateMessageSettings = privateMessageSettings

    override suspend fun setPrivateMessageSettings(settings: PrivateMessageSettings) {
        privateMessageSettings = settings
    }

    override suspend fun blockPerson(session: UInt) {
        blockFailure?.let { throw it }
        val name = server.people.firstOrNull { it.session == session }?.name.orEmpty()
        blocked += BlockedPerson(
            id = nextBlockId++,
            name = name,
            serverLabel = "",
            blockedAtMs = 0,
            certHash = certificates[session],
            session = session,
        )
        emit(BridgeEvent.BlockedPeopleChanged(blocked.toList()))
        change(session) { it.copy(blocked = true) }
    }

    // As the engine: the person stays blocked while another entry still covers them.
    override suspend fun unblockPerson(id: Long) {
        val lifted = blocked.filter { it.id == id }
        blocked.removeAll(lifted)
        emit(BridgeEvent.BlockedPeopleChanged(blocked.toList()))
        lifted.mapNotNull { it.session }.distinct().forEach { session ->
            if (blocked.none { it.session == session }) change(session) { it.copy(blocked = false) }
        }
    }

    override suspend fun blockedPeople(): List<BlockedPerson> = blocked.toList()

    // ----- identities -----

    /** The identities on the phone; the certificates themselves are not part of the fake. */
    val identities = CopyOnWriteArrayList(identities)
    private var nextIdentityId = (identities.maxOfOrNull { it.id } ?: 0L) + 1

    override suspend fun identities(): List<Identity> = identities.toList()

    override suspend fun createIdentity(name: String, label: String?): Identity = addIdentity(name, label)

    override suspend fun ensureDefaultIdentity(name: String): Identity =
        identities.firstOrNull { it.isDefault } ?: addIdentity(name, label = null)

    /** The file's bytes stand for the certificate: the same file twice is the same identity. */
    override suspend fun importIdentity(data: ByteArray, password: String, label: String?): Identity {
        if (data.isEmpty()) throw BridgeException.InvalidInput("no identity")
        if (password != filePassword) throw BridgeException.WrongPassword("wrong password")
        val fingerprint = data.joinToString("") { "%02x".format(it) }
        if (identities.any { it.fingerprint == fingerprint }) throw BridgeException.DuplicateIdentity("already there")
        return addIdentity(name = label ?: IMPORTED_NAME, label = label, fingerprint = fingerprint)
    }

    /** The password every identity file of the fake has; empty for none. */
    @Volatile
    var filePassword = ""

    override suspend fun exportIdentity(identityId: Long, password: String): ByteArray {
        exportError?.let { throw it }
        return identity(identityId).fingerprint.encodeToByteArray()
    }

    /** When set, exporting fails with it. */
    @Volatile
    var exportError: BridgeException? = null

    override suspend fun renameIdentity(identityId: Long, label: String): Identity {
        val renamed = identity(identityId).copy(label = label)
        identities.replaceAll { if (it.id == identityId) renamed else it }
        emitIdentities()
        return renamed
    }

    override suspend fun setDefaultIdentity(identityId: Long) {
        identity(identityId)
        identities.replaceAll { it.copy(isDefault = it.id == identityId) }
        emitIdentities()
    }

    override suspend fun deleteIdentity(identityId: Long) {
        val deleted = identity(identityId)
        if (identities.size == 1) throw BridgeException.LastIdentity("the only identity")
        identities.remove(deleted)
        // There is always a default one.
        if (deleted.isDefault) identities[0] = identities[0].copy(isDefault = true)
        emitIdentities()
    }

    private fun addIdentity(name: String, label: String?, fingerprint: String = "fingerprint-$nextIdentityId"): Identity {
        val identity = Identity(
            id = nextIdentityId++,
            label = label ?: name,
            commonName = name,
            fingerprint = fingerprint,
            createdMs = 0,
            isDefault = identities.isEmpty(),
            serverIds = emptyList(),
        )
        identities += identity
        emitIdentities()
        return identity
    }

    private fun identity(id: Long): Identity =
        identities.firstOrNull { it.id == id } ?: throw BridgeException.NotFound("no identity $id")

    private fun emitIdentities() = emit(BridgeEvent.IdentitiesChanged(identities.toList()))

    /** The scan the next "Scan from desktop app" gets; without one the engine has no transfer. */
    @Volatile
    var transfer: TransferScan? = null

    override fun newTransfer(): TransferScan =
        transfer ?: throw BridgeException.Internal("the fake engine has no transfer")

    // ----- phone settings -----

    @Volatile
    var mobileSettings = FAKE_MOBILE_SETTINGS

    /** When set, saving the phone settings fails with it. */
    @Volatile
    var mobileSettingsFailure: BridgeException? = null

    override fun mobileSettings(): MobileSettings = mobileSettings

    override suspend fun setMobileSettings(settings: MobileSettings) {
        mobileSettingsFailure?.let { throw it }
        mobileSettings = settings
        emit(BridgeEvent.MobileSettingsChanged(settings))
    }

    // ----- shared settings -----

    var appSettings = FAKE_APP_SETTINGS

    override fun appSettings(): AppSettings = appSettings

    override suspend fun setAppSettings(settings: AppSettings) {
        appSettings = settings
        emit(BridgeEvent.AppSettingsChanged(settings))
    }

    // ----- content filter -----

    /** "Hide offensive words": off as after a fresh install. */
    @Volatile
    var contentFilter = ContentFilterSettings(enabled = false, ownWords = emptyList())

    /** The languages the app named for the filter's built-in list, in order. */
    val contentFilterLanguages = CopyOnWriteArrayList<String>()

    override fun contentFilter(): ContentFilterSettings = contentFilter

    /** Stands in for the bridge's built-in lists in use, offered by "Import standard list". */
    @Volatile
    var standardWords: List<String> = listOf("darn", "heck")

    override fun contentFilterStandardWords(): List<String> {
        val own = contentFilter.ownWords.map(String::lowercase).toSet()
        return standardWords.filter { it.lowercase() !in own }
    }

    override suspend fun setContentFilter(settings: ContentFilterSettings): ContentFilterSettings {
        if (settings.ownWords.any { it.isBlank() || it.none(Char::isLetterOrDigit) }) throw BridgeException.InvalidInput("not a word")
        val saved = settings.copy(ownWords = settings.ownWords.map(String::trim).distinctBy(String::lowercase))
        if (saved == contentFilter) return saved
        contentFilter = saved
        emit(BridgeEvent.ContentFilterChanged(saved, people.values.sortedBy { it.session }.map { it.copy(name = masked(it.name)) }, emptyList()))
        return saved
    }

    override fun setContentFilterLanguage(language: String) {
        contentFilterLanguages += language
    }

    /**
     * [text] as the bridge shows it: like the real filter, the own words are masked as whole
     * words (first letter, then asterisks) while the filter is on; the fake has no built-in list.
     */
    fun masked(text: String): String {
        val filter = contentFilter
        if (!filter.enabled) return text
        return filter.ownWords.fold(text) { masked, word ->
            Regex("(?<![\\p{L}\\p{N}])${Regex.escape(word)}(?![\\p{L}\\p{N}])", RegexOption.IGNORE_CASE)
                .replace(masked) { it.value.take(1) + "*".repeat(it.value.length - 1) }
        }
    }

    private fun masked(message: ChatMessage): ChatMessage = message.copy(
        senderName = masked(message.senderName),
        content = message.content.copy(
            blocks = message.content.blocks.map { block ->
                if (block is ContentBlock.Paragraph) ContentBlock.Paragraph(block.spans.map { it.copy(text = masked(it.text)) }) else block
            },
        ),
    )

    // ----- themes -----

    var themeSettings = ThemeSettings(
        mode = ThemeMode.SYSTEM,
        appThemeId = FAKE_THEME.id,
        customThemes = emptyList(),
        serverThemes = emptyMap(),
    )

    override fun themeSettings(): ThemeSettings = themeSettings

    override fun builtInThemes(): List<Theme> = listOf(FAKE_THEME)

    override fun themeTokens(themeId: String?, variant: ThemeVariant): ThemeTokens =
        fakeTokens(themeId ?: themeSettings.appThemeId, variant)

    override suspend fun setThemeMode(mode: ThemeMode) {
        changeThemes(themeSettings.copy(mode = mode))
    }

    override suspend fun setAppTheme(themeId: String) {
        findTheme(themeId)
        changeThemes(themeSettings.copy(appThemeId = themeId))
    }

    /** Reads only [FAKE_THEME_CODE], as the theme named "Imported". */
    override fun themeCodePreview(text: String): ThemeCodePreview {
        if (FAKE_THEME_CODE !in text) throw ThemeCodeException.Invalid()
        return ThemeCodePreview(
            name = "Imported",
            dark = FAKE_THEME.dark,
            light = FAKE_THEME.light,
            createdWith = "0.8.0",
            madeWithNewer = false,
            importedId = themeSettings.customThemes.firstOrNull()?.id,
        )
    }

    override suspend fun importThemeCode(text: String): Theme {
        if (FAKE_THEME_CODE !in text) throw BridgeException.InvalidInput("this is not a valid theme code")
        themeSettings.customThemes.firstOrNull()?.let { return it }
        val theme = FAKE_THEME.copy(id = "custom:1", name = "Imported", builtIn = false)
        changeThemes(themeSettings.copy(customThemes = listOf(theme)))
        return theme
    }

    override fun themeShare(themeId: String): ThemeShare {
        val theme = findTheme(themeId)
        return ThemeShare(FAKE_THEME_CODE, "🎨 Mumcord theme \"${theme.name}\" – $FAKE_THEME_CODE")
    }

    override suspend fun deleteCustomTheme(themeId: String) {
        if (findTheme(themeId).builtIn) throw BridgeException.InvalidInput("built-in themes cannot be deleted")
        val appThemeId = if (themeSettings.appThemeId == themeId) FAKE_THEME.id else themeSettings.appThemeId
        changeThemes(
            themeSettings.copy(
                appThemeId = appThemeId,
                customThemes = themeSettings.customThemes.filter { it.id != themeId },
            ),
        )
    }

    override suspend fun setServerTheme(serverId: Long, themeId: String?) {
        themeId?.let(::findTheme)
        val serverThemes = if (themeId == null) {
            themeSettings.serverThemes - serverId
        } else {
            themeSettings.serverThemes + (serverId to themeId)
        }
        changeThemes(themeSettings.copy(serverThemes = serverThemes))
    }

    private fun findTheme(themeId: String): Theme =
        (listOf(FAKE_THEME) + themeSettings.customThemes).firstOrNull { it.id == themeId }
            ?: throw BridgeException.NotFound("unknown theme")

    private fun changeThemes(settings: ThemeSettings) {
        if (settings == themeSettings) return
        themeSettings = settings
        emit(BridgeEvent.ThemesChanged(settings))
    }

    // ----- profile, moderation, activity -----

    var profile = Profile(comment = null, commentText = "", commentImages = emptyList(), avatar = null)
    val moderationCalls = CopyOnWriteArrayList<String>()
    var activity: List<ActivityEntry> = emptyList()

    override suspend fun personProfile(session: UInt): Profile = profile

    override suspend fun setOwnComment(text: String) {
        profile = profile.copy(commentText = text)
        emit(BridgeEvent.ProfileChanged(server.selfSession))
    }

    /** The bytes the app last set as the avatar; null after removing it. */
    @Volatile
    var ownAvatar: ByteArray? = null

    override suspend fun setOwnAvatar(image: ByteArray?) {
        ownAvatar = image
        profile = profile.copy(avatar = image?.let { ImageData(it, "image/png", 1u, 1u, animated = false) })
        emit(BridgeEvent.ProfileChanged(server.selfSession))
    }

    /** Thrown by the next moderation command (move, mute, deafen, kick, ban and its target) instead of acting. */
    @Volatile
    var moderationFailure: BridgeException? = null

    /** What [banTarget] reports about a person. */
    @Volatile
    var banTargetAnswer = BanTarget(
        address = "192.0.2.7",
        onlineSecs = null,
        banListReadable = true,
        hasCertificate = true,
        canKick = true,
        canBan = true,
    )

    /** What the next bans produce, in order; a ban beyond them is saved and removes the person. */
    val banResults = CopyOnWriteArrayList<BanResult>()
    val kickReasons = CopyOnWriteArrayList<String?>()
    val banInputs = CopyOnWriteArrayList<BanInput>()

    private fun moderate() {
        moderationFailure?.let {
            moderationFailure = null
            throw it
        }
    }

    override suspend fun movePerson(session: UInt, channelId: UInt): Boolean {
        moderate()
        moderationCalls += "move $session $channelId"
        change(session) { it.copy(channelId = channelId) }
        return true
    }

    override suspend fun setServerMute(session: UInt, muted: Boolean): Boolean {
        moderate()
        moderationCalls += "mute $session $muted"
        change(session) { it.copy(serverMuted = muted) }
        return true
    }

    override suspend fun setServerDeafen(session: UInt, deafened: Boolean): Boolean {
        moderate()
        moderationCalls += "deafen $session $deafened"
        return true
    }

    override suspend fun kickPerson(session: UInt, reason: String?): Boolean {
        moderate()
        moderationCalls += "kick $session"
        kickReasons += reason
        return true
    }

    override suspend fun banTarget(session: UInt): BanTarget {
        moderate()
        return banTargetAnswer
    }

    override suspend fun banPerson(session: UInt, ban: BanInput): BanResult {
        moderate()
        moderationCalls += "ban $session"
        banInputs += ban
        return if (banResults.isEmpty()) BanResult.Saved(removed = true) else banResults.removeAt(0)
    }

    override fun activityLog(): List<ActivityEntry> = activity

    // ----- server info and connection info -----

    /** What `serverInfo` answers; null while the server is not synced. */
    @Volatile var serverInfoAnswer: ServerInfo? = null

    /** How often the server info was read. */
    @Volatile var serverInfoReads = 0
        private set

    /** Every `watchPersonConnection` call, in order. */
    val connectionWatches = CopyOnWriteArrayList<UInt?>()

    /** When set, reading the server info fails with it. */
    @Volatile var serverInfoFailure: BridgeException? = null

    override suspend fun serverInfo(): ServerInfo? {
        serverInfoReads++
        serverInfoFailure?.let { throw it }
        return serverInfoAnswer
    }

    override suspend fun watchPersonConnection(session: UInt?) {
        connectionWatches += session
    }

    // ----- public servers -----

    /** The public server list as the directory would give it. */
    val publicServers = CopyOnWriteArrayList<PublicServer>()

    /** How often the list was downloaded: on the first call and on every refresh. */
    @Volatile var publicDownloads = 0
        private set

    /** When set, downloading the list fails with it; the list downloaded before stays, as in the bridge. */
    @Volatile var publicListFailure: BridgeException? = null

    /** When set, a download waits for it. */
    @Volatile var publicListGate: CompletableDeferred<Unit>? = null

    /** The list as last downloaded; null before the first download. */
    @Volatile private var downloaded: List<PublicServer>? = null

    /** What listed servers answer, by "host:port"; the others give no answer. */
    val publicPings = ConcurrentHashMap<String, ServerPing>()
    val publicPingRequests = CopyOnWriteArrayList<String>()

    override suspend fun publicServers(query: PublicServerQuery): PublicServerPage {
        val list = downloaded.takeIf { !query.refresh } ?: run {
            publicDownloads++
            publicListGate?.await()
            publicListFailure?.let { throw it }
            publicServers.toList().also { downloaded = it }
        }
        val matching = list.filter {
            it.name.contains(query.search, ignoreCase = true) &&
                (query.countryCode == null || it.countryCode == query.countryCode)
        }
        return PublicServerPage(
            servers = matching.drop(query.offset.toInt()).take(query.limit.toInt()),
            total = matching.size.toUInt(),
        )
    }

    override suspend fun pingPublicServer(host: String, port: UShort): ServerPing? {
        publicPingRequests += "$host:$port"
        return publicPings["$host:$port"]
    }

    // Crash reports are not part of the session yet; the fake never sends anything.
    override suspend fun crashUpload(id: String, comment: String) {}

    /** [text] is what "Edit" loads into the message field; null for a message without text. */
    private fun appendOwn(chat: ChatId, content: MessageContent, text: String? = null): ChatMessage {
        val message = chatMessage(
            id = "own-${nextMessageId++}",
            chat = chat,
            own = true,
            sentAtMs = ownSentAtMs,
            content = content,
            edit = text?.let { EditOffer.Text(it) } ?: EditOffer.NotOffered,
        ).let { it.copy(quote = it.quote.copy(snippet = text.orEmpty())) }
        messages.getOrPut(chat) { CopyOnWriteArrayList() } += message
        listConversation(message, peerName = null, peerSession = null)
        return message
    }

    private fun finishConnecting() {
        emit(BridgeEvent.ConnectionChanged(ConnectionState.Connected))
        emit(BridgeEvent.ServerSynced(server))
        if (talkMode == TalkMode.CONTINUOUS) change(server.selfSession) { it.alwaysOn() }
    }
}
