// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.ui.connected

import android.content.Context
import androidx.core.content.edit

/**
 * Remembers whether "Bots on this server" is open, across connections and restarts (FR-5.137),
 * as the desktop remembers its sections. It stays on the phone.
 */
interface BotsSectionStore {
    var open: Boolean
}

/** For tests and previews: forgets with the process. */
class InMemoryBotsSectionStore(override var open: Boolean = false) : BotsSectionStore

class PreferencesBotsSectionStore(context: Context) : BotsSectionStore {
    private val preferences = context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    override var open: Boolean
        get() = preferences.getBoolean(KEY_OPEN, false)
        set(value) = preferences.edit { putBoolean(KEY_OPEN, value) }

    private companion object {
        const val FILE = "channel_list"
        const val KEY_OPEN = "bots_open"
    }
}
