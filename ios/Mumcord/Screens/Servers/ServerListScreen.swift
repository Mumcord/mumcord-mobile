// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import SwiftUI

/// Room to scroll the last row out from under the add button.
private let fabClearance: CGFloat = 84

/// The saved servers with people online and latency, and the way to add, edit, remove and
/// connect. While `editing`, every row offers Edit and Remove instead of Connect. "Find more"
/// leads to the public server browser, the settings icon (mockup `01-server-list`) to what works
/// without a connection: identities, themes and settings. The mockup's search icon is left out
/// until searching the list exists. After a crash in an earlier run the list says so
/// (`crashNotice`, FR-5.103; no mockup), and a newer release is offered (`update`, FR-5.102; no
/// mockup), as on Android.
struct ServerListScreen: View {
    let rows: [ServerRow]
    let loaded: Bool
    let editing: Bool
    let failure: ConnectFailure?
    let onConnect: (Int64) -> Void
    let onCancelConnect: () -> Void
    let onAdd: () -> Void
    let onToggleEditing: () -> Void
    let onEdit: (Int64) -> Void
    let onRemove: (Int64) -> Void
    let onRetry: () -> Void
    let onDismissError: () -> Void
    let onOpenSettings: () -> Void
    let onMore: () -> Void
    var onScan: () -> Void = {}
    var onBrowsePublic: () -> Void = {}
    var crashNotice: CrashNotice?
    var onReportCrash: (CrashReport) -> Void = { _ in }
    var onDismissCrash: () -> Void = {}
    /// A newer release (FR-5.102) and where its action goes; nil without one.
    var update: AvailableUpdate?
    var testFlightURL: URL?
    var onDismissUpdate: () -> Void = {}
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        MumcordScreen {
            MumcordAppBar(title: Strings.serversTitle, large: true) {
                MumcordIconButton(icon: MumcordIcons.settings, label: Strings.serversSettings, action: onMore)
                    .accessibilityIdentifier("server-settings")
            }
            if let failure {
                FailureBanner(failure: failure, onRetry: onRetry, onDismiss: onDismissError, onOpenSettings: onOpenSettings)
            }
            if let crashNotice {
                CrashNoticeBanner(notice: crashNotice, onReport: onReportCrash, onDismiss: onDismissCrash)
            }
            if let update {
                UpdateNotice(update: update, testFlightURL: testFlightURL, onDismiss: onDismissUpdate)
            }
            // Nothing to show before the list is read; an empty state would flash by.
            if loaded {
                if rows.isEmpty {
                    EmptyState(onAdd: onAdd, onScan: onScan, onBrowsePublic: onBrowsePublic)
                } else {
                    list
                }
            }
        }
    }

    private var list: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(spacing: 0) {
                    MumcordSectionHeader(
                        title: Strings.serversFavourites,
                        action: editing ? Strings.serversDone : Strings.serversEdit,
                        onAction: onToggleEditing
                    )
                    MumcordList {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            ServerListRow(
                                row: row,
                                divider: index > 0,
                                editing: editing,
                                onConnect: onConnect,
                                onCancelConnect: onCancelConnect,
                                onEdit: onEdit,
                                onRemove: onRemove
                            )
                        }
                    }
                    MumcordSectionHeader(title: Strings.serversFindMore)
                    MumcordList {
                        MumcordListRow(title: Strings.serversBrowsePublic, icon: MumcordIcons.globe, action: onBrowsePublic) {
                            MumcordIcon(icon: MumcordIcons.chevronRight, label: nil, tint: theme.colors.textMuted, size: 18)
                        }
                        .accessibilityIdentifier("server-browse-public")
                    }
                    Color.clear.frame(height: fabClearance)
                }
            }
            MumcordFab(icon: MumcordIcons.plus, label: Strings.serversAdd, action: onAdd)
                .padding(.trailing, MumcordSpace.s4)
                .padding(.bottom, MumcordSpace.s3)
                .accessibilityIdentifier("server-add")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ServerListRow: View {
    let row: ServerRow
    let divider: Bool
    let editing: Bool
    let onConnect: (Int64) -> Void
    let onCancelConnect: () -> Void
    let onEdit: (Int64) -> Void
    let onRemove: (Int64) -> Void

    var body: some View {
        MumcordListRow(
            title: row.name,
            subtitle: row.address,
            status: status,
            divider: divider,
            tall: true,
            leading: { MumcordTile(initials: row.initials, brand: row.highlighted) },
            trailing: {
                if row.connecting {
                    MumcordButton(text: Strings.actionCancel, style: .secondary, small: true, action: onCancelConnect)
                        .accessibilityLabel(Strings.serversCancelDescription(row.name))
                } else if editing {
                    MumcordIconButton(
                        icon: MumcordIcons.edit,
                        label: Strings.serversEditDescription(row.name),
                        action: { onEdit(row.id) }
                    )
                    MumcordIconButton(
                        icon: MumcordIcons.trash,
                        label: Strings.serversRemoveDescription(row.name),
                        action: { onRemove(row.id) }
                    )
                } else {
                    MumcordButton(
                        text: Strings.serversConnect,
                        style: row.highlighted ? .primary : .secondary,
                        small: true,
                        action: { onConnect(row.id) }
                    )
                    .accessibilityLabel(Strings.serversConnectDescription(row.name))
                    .accessibilityIdentifier("server-connect")
                }
            }
        )
        // The row is found as a whole and its buttons stay reachable inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("server-row")
        .onChange(of: row.connecting) { _, connecting in
            // "Connecting…" replaces the ping line without the user looking at it.
            if connecting {
                AccessibilityNotification.Announcement(Strings.serversConnecting).post()
            }
        }
    }

    /// The third line of a row: connecting, or what the server answered to the ping.
    private var status: AnyView? {
        if row.connecting {
            return AnyView(MumcordListRowValue(text: Strings.serversConnecting))
        }
        switch row.ping {
        case .some(.online(let peopleOnline, let latencyMs)):
            return AnyView(
                HStack(spacing: 6) {
                    MumcordDot()
                    MumcordListRowValue(text: Strings.serversOnline(peopleOnline, latencyMs))
                }
            )
        case .some(.offline):
            return AnyView(
                HStack(spacing: 6) {
                    MumcordDot(off: true)
                    MumcordListRowValue(text: Strings.serversOffline)
                }
            )
        case .none:
            return nil
        }
    }
}

/// A failed connection above the list: what went wrong, and the ways on from there.
private struct FailureBanner: View {
    let failure: ConnectFailure
    let onRetry: () -> Void
    let onDismiss: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MumcordBanner(text: message, title: title, icon: MumcordIcons.alert, tone: .danger)
            HStack(spacing: MumcordSpace.s2) {
                if failure.localNetwork != nil {
                    // iOS only lets the user change local network access in its settings.
                    MumcordButton(text: Strings.localNetworkOpenSettings, small: true, action: onOpenSettings)
                        .accessibilityIdentifier("local-network-settings")
                }
                MumcordButton(
                    text: retryText,
                    style: failure.localNetwork == nil ? .primary : .secondary,
                    small: true,
                    action: onRetry
                )
                .accessibilityIdentifier("connect-retry")
                MumcordButton(text: Strings.errorDismiss, style: .ghost, small: true, action: onDismiss)
            }
            .padding(.horizontal, MumcordSpace.s4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("connect-error")
        // The error appears without the user looking at it, so it is spoken.
        .onAppear(perform: announce)
        .onChange(of: failure) { _, _ in announce() }
    }

    private var title: String {
        if let serverName = failure.serverName {
            return Strings.errorTitleServer(serverName)
        }
        return Strings.errorTitle
    }

    private var message: String {
        switch failure.localNetwork {
        case .denied: Strings.localNetworkDenied
        case .suspected: Strings.localNetworkSuspected
        case nil: failure.error.message
        }
    }

    private var retryText: String {
        // A wrong password is not fixed by trying again: the button asks for it instead.
        failure.error == .wrongPassword && failure.serverName != nil ? Strings.errorEnterPassword : Strings.errorRetry
    }

    private func announce() {
        let spoken: String = title + " " + message
        AccessibilityNotification.Announcement(spoken).post()
    }
}

private struct EmptyState: View {
    let onAdd: () -> Void
    let onScan: () -> Void
    let onBrowsePublic: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        VStack(spacing: MumcordSpace.s4) {
            ParagraphText(Strings.serversEmptyTitle, style: .title, color: theme.colors.text)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            ParagraphText(Strings.serversEmptyText, style: .body, color: theme.colors.textSecondary)
                .multilineTextAlignment(.center)
            MumcordButton(text: Strings.serversAdd, icon: MumcordIcons.plus, action: onAdd)
                .accessibilityIdentifier("server-add")
            // The server list of the desktop app can come with a transfer (FR-5.66).
            MumcordButton(text: Strings.identitiesScan, style: .secondary, icon: MumcordIcons.qrCode, action: onScan)
                .accessibilityIdentifier("server-scan")
            MumcordButton(text: Strings.serversBrowsePublic, style: .secondary, icon: MumcordIcons.globe, action: onBrowsePublic)
                .accessibilityIdentifier("server-browse-public")
        }
        .padding(MumcordSpace.s5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
