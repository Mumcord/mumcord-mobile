// SPDX-License-Identifier: AGPL-3.0-only

package app.mumcord.mobile.e2e

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import app.mumcord.mobile.MainActivity
import app.mumcord.mobile.ui.connected.INFO_ROW_TEST_TAG
import app.mumcord.mobile.ui.connected.SERVER_INFO_TEST_TAG
import app.mumcord.mobile.ui.connected.SERVER_MENU_INFO_TEST_TAG
import app.mumcord.mobile.ui.connected.SERVER_MENU_TEST_TAG
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * The server info (FR-5.134, AC-5.54) in the real app against the local 1.5 test server, which
 * has no relay: it opens from the server menu at the top of the Channels tab and shows the
 * server's version, the certificate the user just trusted, and the relay rows without
 * "Mumpeer version". Expects fresh app data with local network access granted.
 */
class ServerInfoFlowTest {
    @get:Rule(order = 0)
    val requireServer = RequireTestServer()

    @get:Rule(order = 1)
    val compose = createAndroidComposeRule<MainActivity>()

    private val app by lazy { AppDriver(compose, requireServer.server) }

    @Test
    fun theServerMenuOpensTheServerInfoWithVersionCertificateAndNoRelay() {
        app.chooseTalkMode()
        app.addServer()
        app.tapConnect()
        app.trustCertificate()
        app.awaitChannels()

        compose.onNodeWithTag(SERVER_MENU_TEST_TAG).performClick()
        app.awaitOrFail("the server menu") { app.exists(SERVER_MENU_INFO_TEST_TAG) }
        compose.onNodeWithTag(SERVER_MENU_INFO_TEST_TAG).performClick()
        app.awaitOrFail("the server info") { rows().containsKey("SHA-256") }

        val rows = rows()
        assertTrue("Version row: ${rows["Version"]}", rows["Version"].orEmpty().startsWith("1.5"))
        assertEquals("Trusted, unchanged", rows["Status"])
        assertEquals("No", rows["Mumpeer relay"])
        assertTrue("A server without a relay has no Mumpeer version row", "Mumpeer version" !in rows)
        assertTrue(app.exists(SERVER_INFO_TEST_TAG))
    }

    /** The rows of the open server info by label, read as a screen reader reads them. */
    private fun rows(): Map<String, String> =
        compose.onAllNodesWithTag(INFO_ROW_TEST_TAG).fetchSemanticsNodes().mapNotNull { row ->
            row.config.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull()?.split(": ", limit = 2)
                ?.takeIf { it.size == 2 }
                ?.let { (label, value) -> label to value }
        }.toMap()
}
