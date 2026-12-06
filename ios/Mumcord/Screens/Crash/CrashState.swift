// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge

/// Everything the crash screens show (FR-5.103); see `CrashController`.
struct CrashLocal: Equatable {
    /// The notice on the server list, or nil.
    var notice: CrashNotice?
    /// The list of saved reports, read when it is opened.
    var reports = CrashList.notRead
    /// The open "Send crash report?" sheet, or nil.
    var upload: CrashUpload?
    /// The open delete question, or nil.
    var confirm: CrashDelete?
    /// What the last action on the list did, or nil.
    var status: CrashStatus?

    /// The upload sheet or the delete question is open.
    var sheetOpen: Bool { upload != nil || confirm != nil }
}

/// The notice on the server list after a crash in an earlier run.
enum CrashNotice: Equatable {
    /// The newest new report speaks for all; the others are in the list.
    case crashed(CrashReport)
    /// The report of the notice was sent.
    case sent
}

enum CrashList: Equatable {
    case notRead
    case failed
    case loaded([CrashReport])
}

/// The upload sheet of one report. `preview` is what goes out for the comment `previewFor`; it is
/// nil until read and when the report cannot be read.
struct CrashUpload: Equatable {
    let report: CrashReport
    var comment = ""
    var preview: String?
    var previewFor: String?
    var unreadable = false
    var sending = false
    var failed = false

    /// Nothing is sent that the sheet does not show: the preview must be the one of this comment.
    var canSend: Bool { preview != nil && previewFor == comment && !sending }
}

enum CrashDelete: Equatable {
    case one(CrashReport)
    case all
}

enum CrashStatus: Equatable {
    case sent
    case deleted
    case deletedAll
    case failed
}

/// The reports the app shows, newest first. Phones end apps in the background routinely and
/// without warning, which the engine can only record as an unclean exit of kind `.unexpected`.
/// On a phone that is almost never a crash, so these bring no notice and are not listed.
func shownCrashes(_ reports: [CrashReport]) -> [CrashReport] {
    reports.filter { $0.kind != .unexpected }.sorted { $0.createdMs > $1.createdMs }
}

/// The report the notice names: the newest shown one of the new reports.
func noticeReport(_ unseen: [CrashReport]) -> CrashReport? {
    shownCrashes(unseen).first
}

/// How the crash screens write a report's time: medium date and short time, in the phone's
/// zone and the language of the texts.
struct CrashClock {
    private let formatter: DateFormatter

    init(timeZone: TimeZone = .current, locale: Locale = Strings.locale) {
        formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
    }

    func format(_ createdMs: Int64) -> String {
        formatter.string(from: Date(timeIntervalSince1970: Double(createdMs) / 1000))
    }
}
