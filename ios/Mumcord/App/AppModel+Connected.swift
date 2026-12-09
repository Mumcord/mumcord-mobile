// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge

/// What the user does on the connected screens: tabs, folding, search, joining, the sheets.
/// The state lives in the model, so folded channels and the tab survive a rotation; the end of
/// a connection starts it afresh.
extension AppModel {
    static let maxVolumePercent = 200

    func selectTab(_ tab: ConnectedTab) {
        connectedLocal.tab = tab
        syncChat()
    }

    func toggleCollapsed(_ channelId: UInt32) {
        if connectedLocal.collapsed.contains(channelId) {
            connectedLocal.collapsed.remove(channelId)
        } else {
            connectedLocal.collapsed.insert(channelId)
        }
        connectedLocal.menuChannelId = nil
    }

    /// Folds or unfolds "Bots on this server" and remembers it.
    func toggleBots() {
        connectedLocal.botsOpen.toggle()
        botsSection.open = connectedLocal.botsOpen
    }

    /// Joins a channel; the own channel is left alone. A needed password is asked for by an event.
    func join(_ channelId: UInt32) {
        connectedLocal.menuChannelId = nil
        if store.state.server?.selfChannelId == channelId { return }
        Task { await store.joinChannel(channelId, password: nil) }
    }

    func openChannelMenu(_ channelId: UInt32) {
        connectedLocal.menuChannelId = channelId
    }

    /// "Audio for this channel…" in place of the channel menu.
    func openChannelAudio(_ channelId: UInt32) {
        connectedLocal.menuChannelId = nil
        more.voiceQuality.openChannelAudio(channelId)
    }

    /// The server menu at the top of the Channels tab (decision D-19).
    func openServerMenu() {
        connectedLocal.serverMenuOpen = true
    }

    /// Opens the server info in place of the server menu; it is read as it opens and again
    /// whenever the engine says it may have changed.
    func openServerInfo() {
        connectedLocal.serverMenuOpen = false
        connectedLocal.serverInfoOpen = true
        connectedLocal.serverInfo = nil
        loadServerInfo()
    }

    func loadServerInfo() {
        Task {
            switch await store.serverInfo() {
            // Read while it was closed again: nothing to show any more.
            case .ok(let info):
                if connectedLocal.serverInfoOpen { connectedLocal.serverInfo = info }
            case .failed:
                connectedLocal.serverInfoOpen = false
                store.reportFailure()
            }
        }
    }

    /// Opens the connection info of the person whose sheet is open, in place of the sheet, and
    /// asks the server for their figures while it is open.
    func openConnectionInfo() {
        guard let session = connectedLocal.personSession, !connectedLocal.connectionInfoOpen else { return }
        connectedLocal.connectionInfoOpen = true
        watchConnection(session)
    }

    /// Closes the connection info, which stops asking the server for the person's figures.
    private func closeConnectionInfo() {
        guard connectedLocal.connectionInfoOpen else { return }
        connectedLocal.connectionInfoOpen = false
        watchConnection(nil)
    }

    /// Names the watched person to the engine in the order asked: a close right after an open
    /// must not overtake it, or the server would be asked on with nothing open.
    private func watchConnection(_ session: UInt32?) {
        let previous = connectionWatch
        connectionWatch = Task { [store] in
            await previous?.value
            await store.watchPersonConnection(session)
        }
    }

    func openSearch() {
        connectedLocal.searching = true
    }

    func closeSearch() {
        connectedLocal.searching = false
        connectedLocal.query = ""
    }

    func changeQuery(_ query: String) {
        connectedLocal.query = query
    }

    /// Opens the person sheet. The own entry has none: its controls only make sense for others.
    func openPerson(_ session: UInt32) {
        if store.state.server?.selfSession == session { return }
        closeConnectionInfo()
        connectedLocal.personSession = session
        connectedLocal.volumeDraft = nil
        connectedLocal.moderation = nil
    }

    func changeVolume(_ percent: Int) {
        guard let session = connectedLocal.personSession else { return }
        let clamped = min(max(percent, 0), Self.maxVolumePercent)
        connectedLocal.volumeDraft = clamped
        Task { await store.setPersonVolume(session, percent: clamped) }
    }

    func setLocalMute(_ muted: Bool) {
        guard let session = connectedLocal.personSession else { return }
        Task { await store.setPersonLocalMute(session, muted: muted) }
    }

    func changeChannelPassword(_ password: String) {
        connectedLocal.password = password
    }

    /// Tries the typed channel password; the sheet stays until the server answers.
    func submitChannelPassword() {
        guard let prompt = store.state.channelPassword else { return }
        let password = connectedLocal.password
        if password.isEmpty { return }
        connectedLocal.password = ""
        Task { await store.joinChannel(prompt.channelId, password: password) }
    }

    /// Closes whichever sheet is open; an open password question is given up. A moderation
    /// step and the connection info go back to the person sheet they came from.
    func dismissSheet() {
        if store.state.channelPassword != nil {
            store.dismissChannelPassword()
            connectedLocal.password = ""
        } else if connectedLocal.moderation != nil, uiState.connected?.sheet?.isModeration == true {
            connectedLocal.moderation = nil
        } else if connectedLocal.connectionInfoOpen {
            closeConnectionInfo()
        } else {
            closePerson()
            connectedLocal.menuChannelId = nil
            connectedLocal.outputOpen = false
            connectedLocal.serverMenuOpen = false
            connectedLocal.serverInfoOpen = false
            connectedLocal.serverInfo = nil
        }
    }

    /// Closes the person sheet and the moderation step that replaced it.
    /// "Report" in the person sheet: the sheet closes and the report sheet opens (FR-5.142).
    func reportPerson(_ session: UInt32) {
        closePerson()
        report.openPerson(session)
    }

    func closePerson() {
        closeConnectionInfo()
        connectedLocal.personSession = nil
        connectedLocal.volumeDraft = nil
        connectedLocal.moderation = nil
    }

    func dismissDenied() {
        store.dismissDenied()
    }
}
