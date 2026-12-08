// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import SwiftUI

/// The server menu at the top of the Channels tab (decision D-19).
struct ServerMenuSheet: View {
    let serverName: String
    let actions: ConnectedActions
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        SheetOverlay(title: serverName, onDismiss: actions.dismissSheet) {
            MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
                MumcordListRow(title: Strings.serverInfoTitle, icon: MumcordIcons.info, action: actions.openServerInfo)
                    .accessibilityIdentifier("server-menu-info")
            }
        }
    }
}

/// The server info (FR-5.134): the rows of the desktop's server info panel that make sense on a
/// phone. Everything in it comes from the server and is drawn as plain characters.
struct ServerInfoSheet: View {
    let sections: ServerInfoSections?
    let actions: ConnectedActions

    var body: some View {
        SheetOverlay(title: Strings.serverInfoTitle, onDismiss: actions.dismissSheet) {
            if let sections {
                MumcordSectionHeader(title: Strings.serverInfoSectionServer, padding: MumcordSectionHeader.sheetPadding)
                InfoList(rows: sections.server.map(\.labelAndValue))
                MumcordSectionHeader(title: Strings.serverInfoSectionCertificate, padding: MumcordSectionHeader.sheetPadding)
                InfoList(rows: sections.certificate.map(\.labelAndValue))
            } else {
                Paragraph(Strings.connectionInfoLoading)
            }
        }
    }
}

/// A person's connection info (FR-5.134), in place of their sheet.
struct ConnectionInfoSheet: View {
    let name: String
    let rows: [ConnectionRow]?
    let actions: ConnectedActions

    var body: some View {
        let title = Strings.connectionInfoTitle
        SheetOverlay(title: title, accessibilityTitle: "\(title) · \(name)", onDismiss: actions.dismissSheet) {
            Paragraph(name)
            if let rows, !rows.isEmpty {
                InfoList(rows: rows.map(\.labelAndValue))
            } else if rows != nil {
                // The server returns nothing about people the user may not see the figures of.
                Paragraph(Strings.connectionInfoNone)
            } else {
                Paragraph(Strings.connectionInfoLoading)
            }
        }
    }
}

/// Label and value rows in a card; long values such as a fingerprint wrap.
private struct InfoList: View {
    let rows: [(label: String, value: String)]
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                InfoRow(label: row.label, value: row.value, divider: index > 0)
            }
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String
    let divider: Bool
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        VStack(alignment: .leading, spacing: 2) {
            ParagraphText(label, style: .small, color: colors.textMuted)
            ParagraphText(value, style: .body, color: colors.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, MumcordSpace.s4)
        .padding(.vertical, MumcordSpace.s2)
        .overlay(alignment: .top) {
            if divider {
                Rectangle().fill(colors.border).frame(height: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
        .accessibilityIdentifier("info-row")
    }
}

private func orNone(_ value: String?) -> String {
    value ?? Strings.serverInfoNone
}

private extension ServerInfoRow {
    var labelAndValue: (label: String, value: String) {
        switch self {
        case .name(let name):
            return (Strings.serverInfoName, name)
        case .address(let address):
            return (Strings.serverInfoAddress, orNone(address))
        case .version(let version):
            return (Strings.serverInfoVersion, orNone(version))
        case .operatingSystem(let os):
            return (Strings.serverInfoOs, orNone(os))
        case .mumbot(let bots):
            return (Strings.relayMumbot, bots.isEmpty ? Strings.relayNo : Strings.relayYesNamed(bots.joined(separator: ", ")))
        case .mumbotVersion(let version):
            return (Strings.relayMumbotVersion, orNone(version))
        case .relay(let state, let host):
            return (Strings.relayRelay, relayText(state, host))
        case .mumpeerVersion(let version):
            return (Strings.relayMumpeerVersion, orNone(version))
        case .relayAllows(let uses):
            return (Strings.relayAllows, uses.map(\.text).joined(separator: " · "))
        case .certificateStatus(let trusted):
            return (Strings.serverInfoTlsStatus, trusted ? Strings.serverInfoTrustedUnchanged : Strings.serverInfoNotTrusted)
        case .certificateIssuer(let issuer):
            return (Strings.serverInfoTlsIssuer, orNone(issuer))
        case .certificateValid(let from, let until):
            if let from, let until { return (Strings.serverInfoTlsValid, Strings.serverInfoValidRange(from, until)) }
            return (Strings.serverInfoTlsValid, orNone(from ?? until))
        case .certificateFingerprint(let fingerprint):
            return (Strings.serverInfoSha256, orNone(fingerprint))
        }
    }
}

private func relayText(_ state: RelayState, _ host: String?) -> String {
    switch state {
    case .none: return Strings.relayNo
    case .available: return host.map(Strings.relayAvailableAt) ?? Strings.relayAvailable
    case .botLeft: return Strings.relayUnavailable(Strings.relayReasonBotLeft)
    case .relayDown: return Strings.relayUnavailable(Strings.relayReasonRelayDown)
    case .unavailable: return Strings.relayUnavailablePlain
    case .untrusted: return Strings.relayUntrusted
    case .conflict: return Strings.relayReasonConflict
    }
}

private extension RelayAllowedUse {
    var text: String {
        switch self {
        case .images: return Strings.relayAllowsImages
        case .files: return Strings.relayAllowsFiles
        case .screenSharing: return Strings.relayAllowsScreen
        case .cameras: return Strings.relayAllowsCameras
        }
    }
}

/// Per mille as a percent with one decimal ("1.3"), as on the desktop, in the app's number format.
private func percentText(_ permille: UInt16) -> String {
    Strings.connectionInfoPercent(String(format: "%.1f", locale: Strings.locale, Double(permille) / 10))
}

private func recentName(_ windowSecs: UInt32, minutes: (Int) -> String, seconds: (Int) -> String) -> String {
    let secs = Int(windowSecs)
    return secs % 60 == 0 ? minutes(secs / 60) : seconds(secs)
}

private extension ConnectionRow {
    var labelAndValue: (label: String, value: String) {
        switch self {
        case .ping(let ms):
            return (Strings.connectionInfoPing, Strings.connectionInfoMs(Int(ms)))
        case .loss(let permille):
            return (Strings.connectionInfoLoss, percentText(permille))
        case .recentLoss(let windowSecs, let permille):
            let name = recentName(
                windowSecs,
                minutes: Strings.connectionInfoLossRecentMinutes,
                seconds: Strings.connectionInfoLossRecentSeconds
            )
            return (name, percentText(permille))
        case .late(let permille):
            return (Strings.connectionInfoLate, percentText(permille))
        case .recentLate(let windowSecs, let permille):
            let name = recentName(
                windowSecs,
                minutes: Strings.connectionInfoLateRecentMinutes,
                seconds: Strings.connectionInfoLateRecentSeconds
            )
            return (name, percentText(permille))
        case .bandwidth(let kbps):
            return (Strings.connectionInfoBandwidth, Strings.connectionInfoKbps(Int(kbps)))
        case .transport(let transport):
            return (Strings.connectionInfoTransport, transport == .udp ? "UDP" : "TCP")
        case .client(let client):
            return (Strings.connectionInfoClient, client)
        case .operatingSystem(let os):
            return (Strings.connectionInfoOs, os)
        }
    }
}
