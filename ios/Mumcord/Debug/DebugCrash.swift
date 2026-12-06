// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation
import MumcordBridge

/// The debug action that ends the app on purpose (`-mumcordCrash swift|exception`, see
/// `AppDebugLaunch`), so the whole way of a crash report can be tried in the simulator: the
/// handler, the next start and the notice (AC-5.40).
enum DebugCrash {
    static func scheduleFromLaunchArguments(_ defaults: UserDefaults = .standard) {
        guard let kind = defaults.string(forKey: "mumcordCrash") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            switch kind {
            case "exception":
                NSException(name: .invalidArgumentException, reason: "debug crash of Lea at 10.0.0.7", userInfo: nil).raise()
            default:
                // The message names a person and an address, as a real one might; the report
                // must not keep it.
                preconditionFailure("debug crash of Lea at 10.0.0.7")
            }
        }
    }
}

/// The crash reports the engine saved on this simulator, as the app reads them, except that
/// sending one is refused: a debug launch never contacts the crash server.
final class RealCrashesWithoutUpload: CrashSource {
    func list() throws -> [CrashReport] { try crashList() }
    func takeUnseen() throws -> [CrashReport] { try crashTakeUnseen() }
    func preview(id: String, comment: String) throws -> String { try crashUploadPreview(id: id, comment: comment) }
    func delete(id: String) throws { try crashDelete(id: id) }
    func deleteAll() throws { try crashDeleteAll() }
    func upload(id: String, comment: String) async -> Bool { false }
}
#endif
