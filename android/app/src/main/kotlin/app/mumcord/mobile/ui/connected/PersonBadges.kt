// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import app.mumcord.mobile.R
import app.mumcord.mobile.design.components.MumcordBotBadge
import app.mumcord.mobile.design.components.MumcordUsesMumcordBadge

/** The badge after a person's name, or null for none. */
fun PersonBadge.slot(): (@Composable () -> Unit)? = when (this) {
    PersonBadge.None -> null
    PersonBadge.Mumcord -> { { MumcordUsesMumcordBadge(stringResource(R.string.mumcord_badge)) } }
    PersonBadge.Bot -> { { MumcordBotBadge(stringResource(R.string.bot_badge)) } }
}

/**
 * What a bot does in the desktop's wording ("Relay", "Chat history"); a module the app does not
 * know is shown as the bot sent it (lowercase letters, digits, `-` and `.`, checked by the engine).
 */
@Composable
fun botModuleNames(modules: List<String>): List<String> = modules.map {
    when (it) {
        "peer" -> stringResource(R.string.bot_module_peer)
        "music" -> stringResource(R.string.bot_module_music)
        "history" -> stringResource(R.string.bot_module_history)
        "webhook" -> stringResource(R.string.bot_module_webhook)
        else -> it
    }
}

/**
 * The line of a bot under "Bots on this server": its channel first, so it is never cut off,
 * then what it does, for example "in Lobby · Relay · Chat history". Names are untrusted and only
 * ever drawn as plain text.
 */
@Composable
fun botLine(channelName: String?, modules: List<String>): String =
    (listOfNotNull(channelName?.let { stringResource(R.string.bots_in_channel, it) }) + botModuleNames(modules))
        .joinToString(BOT_LINE_SEPARATOR)

/** What TalkBack reads for the badge, next to the name; null for none. */
@Composable
fun PersonBadge.description(): String? = when (this) {
    PersonBadge.None -> null
    PersonBadge.Mumcord -> stringResource(R.string.mumcord_badge)
    PersonBadge.Bot -> stringResource(R.string.bot_badge)
}

const val BOT_LINE_SEPARATOR = " · "
