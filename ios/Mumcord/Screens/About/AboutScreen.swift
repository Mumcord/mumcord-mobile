// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// The legal notice of mumcord.app, which names how to contact the Mumcord team.
let legalNoticeURL = URL(string: "https://mumcord.app/en/legal-notice")!

/// About Mumcord (FR-5.100, no mockup): the app and engine versions, the third-party licences,
/// the source code of this version (AGPL-3.0), the saved crash reports (FR-5.103), how to report
/// abuse (FR-5.142) and what the app contacts besides the servers. A newer release is offered at
/// the top (FR-5.102).
struct AboutScreen: View {
    let state: AboutUiState
    let onBack: () -> Void
    let onLicences: () -> Void
    let onCrashReports: () -> Void
    let onDismissUpdate: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            MumcordAppBar(title: Strings.aboutTitle, onBack: onBack, backLabel: Strings.aboutBack)
            ScrollView {
                VStack(alignment: .leading, spacing: MumcordSpace.s3) {
                    if let update = state.update {
                        UpdateNotice(update: update, testFlightURL: state.testFlightURL, onDismiss: onDismissUpdate)
                    }
                    MumcordList {
                        MumcordListRow(
                            title: Strings.aboutVersion,
                            icon: MumcordIcons.star,
                            trailing: { MumcordListRowValue(text: state.appVersion) }
                        )
                        MumcordListRow(
                            title: Strings.aboutEngine,
                            icon: MumcordIcons.settings,
                            divider: true,
                            trailing: { MumcordListRowValue(text: state.engineVersion) }
                        )
                    }
                    MumcordList {
                        MumcordListRow(
                            title: Strings.aboutLicences,
                            icon: MumcordIcons.list,
                            action: onLicences,
                            trailing: { chevron }
                        )
                        .accessibilityIdentifier("about-licences")
                        MumcordListRow(
                            title: Strings.aboutSource,
                            subtitle: Strings.aboutSourceSub,
                            icon: MumcordIcons.link,
                            divider: true,
                            action: { openURL(state.sourceURL) },
                            trailing: { chevron }
                        )
                        .wrapping()
                        .accessibilityIdentifier("about-source")
                        MumcordListRow(
                            title: Strings.aboutCrashReports,
                            icon: MumcordIcons.alert,
                            divider: true,
                            action: onCrashReports,
                            trailing: { chevron }
                        )
                        .accessibilityIdentifier("about-crash-reports")
                        // Reporting itself is in the person's and the message's menu (FR-5.142);
                        // this says where it is and how else to reach the team.
                        MumcordListRow(
                            title: Strings.aboutReportAbuse,
                            subtitle: Strings.aboutReportAbuseSub,
                            icon: MumcordIcons.shield,
                            divider: true,
                            action: { openURL(legalNoticeURL) },
                            trailing: { chevron }
                        )
                        .wrapping()
                        .accessibilityIdentifier("about-report-abuse")
                    }
                    VStack(alignment: .leading, spacing: MumcordSpace.s3) {
                        Paragraph(Strings.aboutLicenceText)
                        Paragraph(Strings.aboutPrivacyText)
                        Paragraph(Strings.aboutPrivacyReports)
                    }
                    .padding(.horizontal, MumcordSpace.s4)
                }
                .padding(.top, MumcordSpace.s2)
                .padding(.bottom, MumcordSpace.s4)
            }
        }
        .accessibilityIdentifier("about")
    }

    private var chevron: some View {
        MumcordIcon(icon: MumcordIcons.chevronRight, label: nil, tint: theme.colors.textMuted)
    }
}

/// The third-party licences of this build, as bundled into the app (`THIRD_PARTY_NOTICES.txt`).
struct LicencesScreen: View {
    let licences: Licences
    let onBack: () -> Void
    let onRetry: () -> Void
    @Environment(\.mumcordTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let colors = theme.colors
        VStack(spacing: 0) {
            MumcordAppBar(title: Strings.aboutLicences, onBack: onBack, backLabel: Strings.licencesBack)
            switch licences {
            case .loaded(let blocks):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                            if block.heading {
                                ParagraphText(block.text, style: .smallStrong, color: colors.text)
                                    .accessibilityAddTraits(.isHeader)
                                    .padding(EdgeInsets(top: MumcordSpace.s4, leading: MumcordSpace.s4, bottom: MumcordSpace.s2, trailing: MumcordSpace.s4))
                            } else {
                                // Licence texts keep their line breaks and indents, which a
                                // fixed-width font shows as meant.
                                Text(verbatim: block.text)
                                    .font(.system(size: TextToken.caption.size * scale, design: .monospaced))
                                    .foregroundStyle(colors.textSecondary)
                                    .padding(EdgeInsets(top: MumcordSpace.s2, leading: MumcordSpace.s4, bottom: MumcordSpace.s2, trailing: MumcordSpace.s4))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .failed:
                VStack(alignment: .leading, spacing: MumcordSpace.s2) {
                    MumcordBanner(text: Strings.licencesFailed, icon: MumcordIcons.alert, tone: .danger)
                        .onAppear { AccessibilityNotification.Announcement(Strings.licencesFailed).post() }
                    MumcordButton(text: Strings.licencesRetry, small: true, action: onRetry)
                        .accessibilityIdentifier("licences-retry")
                        .padding(.horizontal, MumcordSpace.s4)
                }
                .padding(.top, MumcordSpace.s2)
                Spacer()
            case .loading, .notRead:
                // Reading takes a moment at most; an empty page is calmer than a flashing spinner.
                Spacer()
            }
        }
        .accessibilityIdentifier("licences")
    }
}

/// "Version X is available" (FR-5.102, no mockup) on the server list and the About screen. iOS
/// cannot install what a release carries, so the notice only names the version; "Open
/// TestFlight" opens the TestFlight page of the build, where TestFlight installs the update. A
/// build without a configured TestFlight page has no action. "Not now" hides the notice until a
/// newer release.
struct UpdateNotice: View {
    let update: AvailableUpdate
    let testFlightURL: URL?
    let onDismiss: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        let title = Strings.updateAvailable(update.version.description)
        VStack(alignment: .leading, spacing: 0) {
            MumcordBanner(text: title, icon: MumcordIcons.star, tone: .info)
            HStack(spacing: MumcordSpace.s2) {
                if let testFlightURL {
                    MumcordButton(text: Strings.updateTestFlight, small: true) { openURL(testFlightURL) }
                        .accessibilityIdentifier("update-testflight")
                }
                MumcordButton(text: Strings.updateNotNow, style: .ghost, small: true, action: onDismiss)
                    .accessibilityIdentifier("update-dismiss")
            }
            .padding(.horizontal, MumcordSpace.s4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("update-notice")
        // It appears without the user looking at it, so it is spoken, as Android's polite live
        // region does.
        .onAppear { AccessibilityNotification.Announcement(title).post() }
    }
}
