// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import Observation

/// Crash reports as on the desktop and on Android (FR-5.103): the notice after a crash, the list
/// of saved reports with delete, and the upload sheet. A report leaves the phone only through
/// `send`, the user's own "Send report" in the sheet that shows exactly what goes out. Created
/// once per app start, so the new reports are taken once.
@MainActor
@Observable
final class CrashController {
    private(set) var local = CrashLocal()

    @ObservationIgnored private let source: CrashSource
    @ObservationIgnored private let log: @Sendable (String) -> Void
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    init(source: CrashSource, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.source = source
        self.log = log
        Task { [weak self] in
            guard let self else { return }
            let unseen = await self.read("reading new crash reports") { try $0.takeUnseen() }
            if let report = unseen.flatMap(noticeReport) { self.local.notice = .crashed(report) }
        }
    }

    func dismissNotice() {
        local.notice = nil
    }

    /// Reads the list when it opens; what the last action did is forgotten.
    func loadReports() {
        local.status = nil
        Task { await reload() }
    }

    func openUpload(_ report: CrashReport) {
        local.upload = CrashUpload(report: report)
        local.status = nil
        refreshPreview()
    }

    func changeComment(_ comment: String) {
        guard local.upload != nil else { return }
        local.upload?.comment = comment
        local.upload?.failed = false
        refreshPreview()
    }

    func cancelUpload() {
        previewTask?.cancel()
        local.upload = nil
    }

    /// Sends the open report with its comment, only when the sheet shows that very text.
    func send() {
        guard var upload = local.upload, upload.canSend else { return }
        upload.sending = true
        upload.failed = false
        local.upload = upload
        let source = source
        Task {
            let sent = await source.upload(id: upload.report.id, comment: upload.comment)
            if sent {
                if case .crashed(let report) = local.notice, report.id == upload.report.id { local.notice = .sent }
                local.upload = nil
                local.status = .sent
                if case .loaded = local.reports { await reload() }
            } else {
                // It stays on the phone; the sheet stays open to try again.
                local.upload?.sending = false
                local.upload?.failed = true
            }
        }
    }

    func askDelete(_ report: CrashReport) {
        local.confirm = .one(report)
    }

    func askDeleteAll() {
        local.confirm = .all
    }

    func cancelDelete() {
        local.confirm = nil
    }

    func confirmDelete() {
        guard let target = local.confirm else { return }
        local.confirm = nil
        local.status = nil
        Task {
            let deleted = await read("deleting crash reports") { source in
                switch target {
                case .one(let report): try source.delete(id: report.id)
                case .all: try source.deleteAll()
                }
            } != nil
            if deleted, case .crashed(let shown) = local.notice {
                switch target {
                case .all: local.notice = nil
                case .one(let report): if report.id == shown.id { local.notice = nil }
                }
            }
            local.status = switch (deleted, target) {
            case (false, _): .failed
            case (true, .all): .deletedAll
            case (true, .one): .deleted
            }
            await reload()
        }
    }

    private func reload() async {
        let reports = await read("reading the crash reports") { try $0.list() }
        local.reports = reports.map { .loaded(shownCrashes($0)) } ?? .failed
    }

    /// Reads what the open sheet would send; a newer comment replaces an older reading.
    private func refreshPreview() {
        guard let upload = local.upload else { return }
        previewTask?.cancel()
        previewTask = Task {
            let text = await read("reading the crash report for the upload") {
                try $0.preview(id: upload.report.id, comment: upload.comment)
            }
            guard !Task.isCancelled, var open = local.upload,
                  open.report.id == upload.report.id, open.comment == upload.comment else { return }
            open.preview = text
            open.previewFor = upload.comment
            open.unreadable = text == nil
            local.upload = open
        }
    }

    /// Runs `block` off the main thread, where the files are read; a failure is logged by its
    /// kind only (the detail names files) and gives nil.
    private func read<Value: Sendable>(
        _ what: String,
        _ block: @escaping @Sendable (CrashSource) throws -> Value
    ) async -> Value? {
        let source = source
        let log = log
        return await Task.detached {
            do {
                return try block(source)
            } catch {
                log("\(what) failed (\(type(of: error)))")
                return nil
            }
        }.value
    }
}
