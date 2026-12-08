// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import app.mumcord.mobile.design.components.MumcordScreen
import app.mumcord.mobile.ui.about.AboutScreen
import app.mumcord.mobile.ui.about.LicencesScreen
import app.mumcord.mobile.ui.chat.ChatClock
import app.mumcord.mobile.ui.crash.CrashClock
import app.mumcord.mobile.ui.crash.CrashReportsScreen
import app.mumcord.mobile.ui.profile.EditProfileScreen
import app.mumcord.mobile.ui.themes.ThemesScreen
import kotlinx.coroutines.flow.StateFlow

/**
 * The open page of the More tab, or [main] (its list) while none is open. The same pages serve
 * the More tab of a connection and the server list's More screen without one.
 */
@Composable
fun MorePages(
    more: MoreUiState,
    actions: MoreController,
    inputLevel: StateFlow<Int>,
    clock: ChatClock,
    topInsets: WindowInsets,
    main: @Composable () -> Unit,
) {
    when (more.page) {
        MorePage.Main -> main()
        MorePage.Activity -> ActivityScreen(more, actions, clock, topInsets)
        // Null for the moment the voice settings are being read.
        MorePage.Settings -> more.settings?.let { SettingsScreen(it, actions, inputLevel, topInsets) }
        MorePage.OwnWords -> more.ownWords?.let { OwnWordsScreen(it, actions, topInsets) }
        // Null for the moment the profile or the themes are being read.
        MorePage.EditProfile -> more.profileEdit?.let { EditProfileScreen(it, actions.profile, topInsets) }
        MorePage.Themes -> more.themes?.let { ThemesScreen(it, actions.themes, onBack = actions::back, topInsets = topInsets) }
        MorePage.About -> more.about?.let {
            AboutScreen(it, actions::back, actions::openLicences, actions::openCrashReports, actions.about::dismissUpdate, topInsets)
        }
        MorePage.CrashReports -> more.crashReports?.let {
            CrashReportsScreen(it, actions.crashes, actions::back, topInsets, CrashClock(clock))
        }
        MorePage.Licences -> more.licences?.let { LicencesScreen(it, actions::back, actions.about::loadLicences, topInsets) }
    }
}

/**
 * The server list's More screen, without a connection: the More list with a back button and
 * the pages it leads to, on the app's backdrop (the connected shell draws it behind the More tab).
 */
@Composable
fun ServerListMoreScreen(
    more: MoreUiState,
    actions: MoreController,
    inputLevel: StateFlow<Int>,
    clock: ChatClock,
    onIdentities: () -> Unit,
    onBack: () -> Unit,
    topInsets: WindowInsets,
    bottomInsets: WindowInsets,
) {
    MumcordScreen {
        // There is no tab bar below it here, so it keeps clear of the navigation bar itself.
        Box(Modifier.weight(1f).windowInsetsPadding(bottomInsets)) {
            MorePages(more, actions, inputLevel, clock, topInsets) {
                MoreScreen(
                    state = more,
                    actions = actions,
                    // Neither is offered without a connection.
                    onBlocked = {},
                    onIdentities = onIdentities,
                    onDisconnect = {},
                    topInsets = topInsets,
                    onBack = onBack,
                )
            }
        }
    }
}
