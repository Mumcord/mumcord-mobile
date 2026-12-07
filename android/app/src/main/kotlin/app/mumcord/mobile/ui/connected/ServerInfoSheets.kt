// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.mumcord.mobile.R
import app.mumcord.mobile.bridge.RelayAllowedUse
import app.mumcord.mobile.bridge.RelayState
import app.mumcord.mobile.bridge.VoiceTransport
import app.mumcord.mobile.design.components.MumcordList
import app.mumcord.mobile.design.components.MumcordListRow
import app.mumcord.mobile.design.components.MumcordSectionHeader
import app.mumcord.mobile.design.components.SheetSectionPadding
import app.mumcord.mobile.design.icons.MumcordIcons
import app.mumcord.mobile.design.theme.MumcordTheme
import app.mumcord.mobile.design.tokens.MumcordSpace
import app.mumcord.mobile.ui.common.Paragraph
import app.mumcord.mobile.ui.common.SheetOverlay

const val SERVER_MENU_TEST_TAG = "server-menu"
const val SERVER_MENU_INFO_TEST_TAG = "server-menu-info"
const val SERVER_INFO_TEST_TAG = "server-info"
const val CONNECTION_INFO_TEST_TAG = "connection-info"
const val INFO_ROW_TEST_TAG = "info-row"

/** The server menu at the top of the Channels tab (decision D-19). */
@Composable
internal fun ServerMenuSheet(
    serverName: String,
    actions: ConnectedController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    SheetOverlay(serverName, actions::dismissSheet, topInsets, bottomInsets) {
        MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover) {
            MumcordListRow(
                title = stringResource(R.string.server_info_title),
                icon = MumcordIcons.Info,
                onClick = actions::openServerInfo,
                modifier = Modifier.testTag(SERVER_MENU_INFO_TEST_TAG),
            )
        }
    }
}

/**
 * The server info (FR-5.134): the rows of the desktop's server info panel that make sense on a
 * phone. Everything in it comes from the server and is drawn as plain characters.
 */
@Composable
internal fun ServerInfoSheet(
    sheet: ConnectedSheet.ServerInfoSheet,
    actions: ConnectedController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    val title = stringResource(R.string.server_info_title)
    SheetOverlay(title, actions::dismissSheet, topInsets, bottomInsets) {
        val sections = sheet.sections
        if (sections == null) {
            Paragraph(stringResource(R.string.connection_info_loading), Modifier.testTag(SERVER_INFO_TEST_TAG))
            return@SheetOverlay
        }
        MumcordSectionHeader(stringResource(R.string.server_info_section_server), padding = SheetSectionPadding)
        InfoList(sections.server.map { it.labelAndValue() }, Modifier.testTag(SERVER_INFO_TEST_TAG))
        MumcordSectionHeader(stringResource(R.string.server_info_section_certificate), padding = SheetSectionPadding)
        InfoList(sections.certificate.map { it.labelAndValue() })
    }
}

/** A person's connection info (FR-5.134), in place of their sheet. */
@Composable
internal fun ConnectionInfoSheet(
    sheet: ConnectedSheet.ConnectionInfo,
    actions: ConnectedController,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    val title = stringResource(R.string.connection_info_title)
    SheetOverlay(title, actions::dismissSheet, topInsets, bottomInsets, paneTitle = "$title · ${sheet.name}") {
        Paragraph(sheet.name)
        val rows = sheet.rows
        when {
            rows == null -> Paragraph(stringResource(R.string.connection_info_loading), Modifier.testTag(CONNECTION_INFO_TEST_TAG))
            // The server returns nothing about people the user may not see the figures of.
            rows.isEmpty() -> Paragraph(stringResource(R.string.connection_info_none), Modifier.testTag(CONNECTION_INFO_TEST_TAG))
            else -> InfoList(rows.map { it.labelAndValue() }, Modifier.testTag(CONNECTION_INFO_TEST_TAG))
        }
    }
}

/** Label and value rows in a card; long values such as a fingerprint wrap. */
@Composable
private fun InfoList(rows: List<Pair<String, String>>, modifier: Modifier = Modifier) {
    MumcordList(horizontalMargin = 0.dp, background = MumcordTheme.colors.bgHover, modifier = modifier) {
        rows.forEachIndexed { index, (label, value) -> InfoRow(label, value, divider = index > 0) }
    }
}

@Composable
private fun InfoRow(label: String, value: String, divider: Boolean) {
    val colors = MumcordTheme.colors
    val line = if (divider) {
        Modifier.drawBehind {
            val y = 0.5.dp.toPx()
            drawLine(colors.border, Offset(0f, y), Offset(size.width, y), strokeWidth = 1.dp.toPx())
        }
    } else {
        Modifier
    }
    Column(
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = Modifier
            .fillMaxWidth()
            .then(line)
            .padding(horizontal = MumcordSpace.s4, vertical = MumcordSpace.s2)
            .semantics(mergeDescendants = true) { contentDescription = "$label: $value" }
            .testTag(INFO_ROW_TEST_TAG),
    ) {
        BasicText(label, style = MumcordTheme.typography.small.copy(color = colors.textMuted))
        BasicText(value, style = MumcordTheme.typography.body.copy(color = colors.text))
    }
}

@Composable
private fun orNone(value: String?): String = value ?: stringResource(R.string.server_info_none)

@Composable
private fun ServerInfoRow.labelAndValue(): Pair<String, String> = when (this) {
    is ServerInfoRow.Name -> stringResource(R.string.server_info_name) to name
    is ServerInfoRow.Address -> stringResource(R.string.server_info_address) to orNone(address)
    is ServerInfoRow.Version -> stringResource(R.string.server_info_version) to orNone(version)
    is ServerInfoRow.OperatingSystem -> stringResource(R.string.server_info_os) to orNone(os)
    is ServerInfoRow.Mumbot -> stringResource(R.string.relay_mumbot) to
        if (bots.isEmpty()) stringResource(R.string.relay_no) else stringResource(R.string.relay_yes_named, bots.joinToString(", "))
    is ServerInfoRow.MumbotVersion -> stringResource(R.string.relay_mumbot_version) to orNone(version)
    is ServerInfoRow.Relay -> stringResource(R.string.relay_relay) to relayText(state, host)
    is ServerInfoRow.MumpeerVersion -> stringResource(R.string.relay_mumpeer_version) to orNone(version)
    is ServerInfoRow.RelayAllows -> stringResource(R.string.relay_allows) to
        uses.map { stringResource(it.text()) }.joinToString(" · ")
    is ServerInfoRow.CertificateStatus -> stringResource(R.string.server_info_tls_status) to
        stringResource(if (trusted) R.string.server_info_trusted_unchanged else R.string.server_info_not_trusted)
    is ServerInfoRow.CertificateIssuer -> stringResource(R.string.server_info_tls_issuer) to orNone(issuer)
    is ServerInfoRow.CertificateValid -> stringResource(R.string.server_info_tls_valid) to
        if (from != null && until != null) stringResource(R.string.server_info_valid_range, from, until) else orNone(from ?: until)
    is ServerInfoRow.CertificateFingerprint -> stringResource(R.string.server_info_sha256) to orNone(fingerprint)
}

@Composable
private fun relayText(state: RelayState, host: String?): String = when (state) {
    RelayState.NONE -> stringResource(R.string.relay_no)
    RelayState.AVAILABLE ->
        if (host != null) stringResource(R.string.relay_available_at, host) else stringResource(R.string.relay_available)
    RelayState.BOT_LEFT -> stringResource(R.string.relay_unavailable, stringResource(R.string.relay_reason_bot_left))
    RelayState.RELAY_DOWN -> stringResource(R.string.relay_unavailable, stringResource(R.string.relay_reason_relay_down))
    RelayState.UNAVAILABLE -> stringResource(R.string.relay_unavailable_plain)
    RelayState.UNTRUSTED -> stringResource(R.string.relay_untrusted)
    RelayState.CONFLICT -> stringResource(R.string.relay_reason_conflict)
}

private fun RelayAllowedUse.text(): Int = when (this) {
    RelayAllowedUse.IMAGES -> R.string.relay_allows_images
    RelayAllowedUse.FILES -> R.string.relay_allows_files
    RelayAllowedUse.SCREEN_SHARING -> R.string.relay_allows_screen
    RelayAllowedUse.CAMERAS -> R.string.relay_allows_cameras
}

/** Per mille as a percent with one decimal ("1.3"), as on the desktop, in the phone's number format. */
private fun UShort.percentText(): String = "%.1f".format(toInt() / PERMILLE_PER_PERCENT)

private const val PERMILLE_PER_PERCENT = 10.0

@Composable
private fun recentName(windowSecs: UInt, minutes: Int, seconds: Int): String {
    val secs = windowSecs.toInt()
    return if (secs % SECONDS_PER_MINUTE == 0) {
        stringResource(minutes, secs / SECONDS_PER_MINUTE)
    } else {
        stringResource(seconds, secs)
    }
}

private const val SECONDS_PER_MINUTE = 60

@Composable
private fun ConnectionRow.labelAndValue(): Pair<String, String> = when (this) {
    is ConnectionRow.Ping -> stringResource(R.string.connection_info_ping) to
        stringResource(R.string.connection_info_ms, ms.toInt())
    is ConnectionRow.Loss -> stringResource(R.string.connection_info_loss) to
        stringResource(R.string.connection_info_percent, permille.percentText())
    is ConnectionRow.RecentLoss ->
        recentName(windowSecs, R.string.connection_info_loss_recent_minutes, R.string.connection_info_loss_recent_seconds) to
            stringResource(R.string.connection_info_percent, permille.percentText())
    is ConnectionRow.Late -> stringResource(R.string.connection_info_late) to
        stringResource(R.string.connection_info_percent, permille.percentText())
    is ConnectionRow.RecentLate ->
        recentName(windowSecs, R.string.connection_info_late_recent_minutes, R.string.connection_info_late_recent_seconds) to
            stringResource(R.string.connection_info_percent, permille.percentText())
    is ConnectionRow.Bandwidth -> stringResource(R.string.connection_info_bandwidth) to
        stringResource(R.string.connection_info_kbps, kbps.toInt())
    is ConnectionRow.Transport -> stringResource(R.string.connection_info_transport) to
        when (transport) {
            VoiceTransport.UDP -> "UDP"
            VoiceTransport.TCP -> "TCP"
        }
    is ConnectionRow.Client -> stringResource(R.string.connection_info_client) to client
    is ConnectionRow.OperatingSystem -> stringResource(R.string.connection_info_os) to os
}
