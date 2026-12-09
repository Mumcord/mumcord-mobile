// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation

/// Stands in for the report service of the Mumcord team in UI tests and screenshots, so no test
/// ever sends a report. It answers in the order of `answers`; the last answer repeats.
actor FakeReportSender: AbuseReportSender {
    /// The number the service gives the report in the mockups.
    static let reportId = "7KQ2XD"

    private var answers: [ReportOutcome]

    init(_ answers: [ReportOutcome]) {
        self.answers = answers
    }

    func send(_ body: Data) async -> ReportOutcome {
        // As long as a real answer takes, so a test sees "Sending…".
        try? await Task.sleep(nanoseconds: 300_000_000)
        return answers.count > 1 ? answers.removeFirst() : answers.first ?? .notSent
    }
}

/// The address of the launch argument `-mumcordReportURL` of a debug build, for trying reports
/// against a local copy of the report service: http or https with a host. Release builds only
/// send to the address of the build configuration.
func debugReportURL(_ defaults: UserDefaults = .standard) -> URL? {
    guard let text = defaults.string(forKey: "mumcordReportURL"),
          let url = URL(string: text),
          ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
          url.host?.isEmpty == false
    else { return nil }
    return url
}
#endif
