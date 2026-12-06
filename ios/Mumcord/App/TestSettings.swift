// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// What a test can change about the app on the real engine. Release builds have none of it.
enum TestSettings {
    /// A ban also covers the address, which every person of the local test server shares (the
    /// host): when set, a ban lasts this many seconds instead of the chosen length, so an
    /// end-to-end test can wait for its end. Debug builds read it from the launch argument
    /// `-mumcordBanSeconds <seconds>`.
    static let banSeconds: UInt32? = {
        #if DEBUG
        banSeconds(UserDefaults.standard)
        #else
        nil
        #endif
    }()

    /// An own message can be edited for 24 hours (FR-5.121, AC-5.45): when set, for this many
    /// milliseconds instead, so a test can see "Edit" no longer offered. Debug builds read it from
    /// the launch argument `-mumcordEditWindowMs <milliseconds>`.
    static let editWindowMs: Int64? = {
        #if DEBUG
        editWindowMs(UserDefaults.standard)
        #else
        nil
        #endif
    }()

    #if DEBUG
    /// Launch arguments of the form `-key value` are readable as user defaults.
    static func banSeconds(_ defaults: UserDefaults) -> UInt32? {
        let seconds = defaults.integer(forKey: "mumcordBanSeconds")
        return seconds > 0 ? UInt32(exactly: seconds) : nil
    }

    static func editWindowMs(_ defaults: UserDefaults) -> Int64? {
        let milliseconds = defaults.integer(forKey: "mumcordEditWindowMs")
        return milliseconds > 0 ? Int64(milliseconds) : nil
    }
    #endif
}
