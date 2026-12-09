// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.BridgeEvent
import app.mumcord.mobile.bridge.ChannelPasswordState
import app.mumcord.mobile.bridge.ConnectionState
import app.mumcord.mobile.bridge.DirectConnections

/** Folds one engine event into the state. Pure, so it can run on any thread and be tested. */
fun SessionState.fold(event: BridgeEvent): SessionState = when (event) {
    is BridgeEvent.ConnectionChanged -> when (val connection = event.state) {
        // The end of a connection also ends its certificate question and forgets its channels.
        is ConnectionState.Disconnected -> copy(
            phase = connection.error
                ?.let { ConnectionPhase.Failed(it.toConnectionError()) }
                ?: ConnectionPhase.Idle,
            certificatePrompt = null,
            server = null,
            activeServerId = activeServerId.takeIf { connection.error != null },
            channelPassword = null,
            denied = null,
            hints = emptyList(),
            activity = emptyList(),
            streams = emptyList(),
            directConnectionsQuestion = false,
            ownCamera = CAMERA_OFF,
            personConnections = emptyMap(),
        )
        ConnectionState.Connecting -> copy(phase = ConnectionPhase.Connecting)
        ConnectionState.Connected ->
            copy(phase = ConnectionPhase.Connected, certificatePrompt = null)
        // The last known channels stay visible while the engine tries to get back in.
        is ConnectionState.Reconnecting -> copy(
            phase = ConnectionPhase.Reconnecting(
                attempt = connection.attempt.toInt(),
                maxAttempts = connection.maxAttempts.toInt(),
            ),
            certificatePrompt = null,
        )
    }
    is BridgeEvent.AudioWantedChanged -> copy(audio = event.audio)
    // Up to 20 a second: the repository keeps the level in a flow of its own, so that only
    // the level meter follows it.
    is BridgeEvent.InputLevelChanged -> this
    is BridgeEvent.CertificatePromptRequired -> copy(
        certificatePrompt = CertificatePromptState(
            fingerprint = event.prompt.fingerprint,
            previousFingerprint = event.prompt.previousFingerprint,
        ),
    )
    // A sync starts the activity log again, as the bridge does; its "connected" entry follows.
    // Session ids of a new sync can mean other people, so their figures go.
    is BridgeEvent.ServerSynced -> copy(
        activity = emptyList(),
        personConnections = emptyMap(),
        server = ServerModel(
            selfSession = event.server.selfSession,
            channels = event.server.channels.associateBy { it.id },
            people = event.server.people.associateBy { it.session },
        ),
    )
    is BridgeEvent.ChannelsChanged -> copy(
        server = server?.let { it.copy(channels = it.channels + event.channels.associateBy { c -> c.id }) },
    )
    is BridgeEvent.ChannelRemoved -> copy(
        server = server?.let { it.copy(channels = it.channels - event.id) },
    )
    is BridgeEvent.PersonChanged -> copy(
        server = server?.let { it.copy(people = it.people + (event.person.session to event.person)) },
    )
    is BridgeEvent.PersonRemoved -> copy(
        server = server?.let { it.copy(people = it.people - event.session) },
        personConnections = personConnections - event.session,
    )
    is BridgeEvent.ServersChanged -> copy(servers = event.servers, serversLoaded = true)
    is BridgeEvent.ChannelPasswordChanged -> copy(
        channelPassword = when (event.state) {
            ChannelPasswordState.REQUIRED -> ChannelPasswordPrompt(event.channelId, wrong = false)
            ChannelPasswordState.WRONG -> ChannelPasswordPrompt(event.channelId, wrong = true)
            ChannelPasswordState.ENDED -> null
        },
    )
    is BridgeEvent.ActionDenied -> copy(denied = DeniedAction(event.channelId, event.detail))
    is BridgeEvent.WhisperEnded -> copy(whispersEnded = whispersEnded + 1)
    is BridgeEvent.IdentitiesChanged -> copy(identities = event.identities)
    is BridgeEvent.MobileSettingsChanged -> copy(mobileSettings = event.settings)
    // A decision in Settings answers a waiting "Allow direct connections?" too.
    is BridgeEvent.AppSettingsChanged -> copy(
        appSettings = event.settings,
        directConnectionsQuestion = directConnectionsQuestion &&
            event.settings.directConnections == DirectConnections.ASK,
    )
    is BridgeEvent.ActivityAdded -> copy(activity = (listOf(event.entry) + activity).take(MAX_ACTIVITY))
    is BridgeEvent.ProfileChanged ->
        if (event.session == server?.selfSession) copy(ownProfileChanges = ownProfileChanges + 1) else this
    is BridgeEvent.ThemesChanged -> copy(themes = event.settings)
    // Chat phase (tasks 5.2/5.3): the state does not follow chat yet.
    is BridgeEvent.BlockedPeopleChanged,
    is BridgeEvent.ChatMessageReceived,
    is BridgeEvent.ChatMessageChanged,
    is BridgeEvent.ChatReactionsChanged,
    is BridgeEvent.ChatNotification,
    is BridgeEvent.ChatUnreadChanged,
    is BridgeEvent.MessageRequestsChanged,
    is BridgeEvent.FileCardChanged,
    is BridgeEvent.FileChipChanged,
    -> this
    is BridgeEvent.StreamsChanged -> copy(streams = event.streams)
    is BridgeEvent.DirectConnectionsQuestion -> copy(directConnectionsQuestion = true)
    is BridgeEvent.OwnCameraChanged -> copy(ownCamera = event.camera)
    is BridgeEvent.ServerInfoChanged -> copy(serverInfoChanges = serverInfoChanges + 1)
    is BridgeEvent.PersonConnectionChanged ->
        copy(personConnections = personConnections + (event.info.session to event.info))
    is BridgeEvent.VoiceSettingsChanged -> copy(voiceSettingsChanges = voiceSettingsChanges + 1)
    // The bridge masks names with the new filter: the people and the log as it shows them now.
    is BridgeEvent.ContentFilterChanged -> copy(
        contentFilter = event.settings,
        contentFilterChanges = contentFilterChanges + 1,
        server = server?.let { it.copy(people = it.people + event.people.associateBy { person -> person.session }) },
        activity = if (server != null) event.activity.take(MAX_ACTIVITY) else activity,
    )
}
