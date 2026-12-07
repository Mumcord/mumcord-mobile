// SPDX-License-Identifier: AGPL-3.0-only
package app.mumcord.mobile.session

import app.mumcord.mobile.bridge.Person

/**
 * A bot that never talks, such as the relay (desktop issue #458). As on the desktop it is listed
 * only under "Bots on this server", never in the channel list, the voice view or a people count.
 */
val Person.isHiddenBot: Boolean
    get() = bot?.voice == false

/** The bots on the server: those listed nowhere else first, then by name (the desktop's order). */
fun serverBots(people: Collection<Person>): List<Person> =
    people
        .filter { it.bot != null }
        .sortedWith(
            compareBy<Person> { !it.isHiddenBot }
                .thenBy(String.CASE_INSENSITIVE_ORDER) { it.name }
                .thenBy { it.session },
        )
