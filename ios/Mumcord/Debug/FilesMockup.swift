// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import Foundation
import MumcordBridge

/// File cards of the Lobby chat for the screenshots, the same as on Android
/// (`ChatScreenshotTest`). No mobile mockup exists; the cards follow the desktop's mockups 2 … 5.
enum FilesMockup {
    private static let hourMs: Int64 = 60 * 60 * 1000

    private static func time(_ minute: Int) -> Int64 {
        let calendar = Calendar.current
        let day = calendar.date(bySettingHour: 18, minute: minute, second: 0, of: Date()) ?? Date()
        return Int64(day.timeIntervalSince1970 * 1000)
    }

    private static func offer(_ id: String, _ name: String, _ session: UInt32?, _ minute: Int, _ card: FileCard) -> ChatMessage {
        var message = chatMessage(
            id: id,
            chat: ChatMockup.lobby,
            senderName: name,
            senderSession: session,
            own: card.own,
            sentAtMs: time(minute),
            content: messageContent("\(name) shared a file")
        )
        message.file = card
        return message
    }

    /// An offer to download, a running download and a downloaded and checked file.
    static func cards() -> [ChatMessage] {
        [
            ChatMockup.messages()[0],
            offer("f1", "Anna", ChatMockup.anna, 50, fileCard(shareId: "a", name: "raid-recording.mp4", senderName: "Anna")),
            offer("f2", "Ben", Mockup.ben, 51, fileCard(
                shareId: "b",
                name: "map-pack.zip",
                size: 120_000_000,
                senderName: "Ben",
                state: .downloading(received: 74_400_000, bytesPerSec: 4_100_000)
            )),
            offer("f3", "Mira", ChatMockup.mira, 52, fileCard(shareId: "c", name: "rules.pdf", size: 830_000, senderName: "Mira", state: .done)),
        ]
    }

    /// An own share with downloaders, a failed download, a sender who went offline and a server
    /// without a relay.
    static func states() -> [ChatMessage] {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return [
            offer("g1", "Lea", nil, 53, fileCard(
                shareId: "d",
                name: "holiday-clip.mp4",
                size: 31_500_000,
                senderName: "Lea",
                own: true,
                share: OwnShare(active: true, endReason: nil, downloadedBy: ["Anna", "Ben"], sendingTo: "Mira", sendingPercent: 41, waiting: 1),
                expiresAtMs: now + 23 * hourMs
            )),
            offer("g2", "Jonas", Mockup.jonas, 54, fileCard(shareId: "e", name: "notes.txt", size: 2_000, senderName: "Jonas", state: .failed(reason: .stalled))),
            offer("g3", "Anna", ChatMockup.anna, 55, fileCard(
                shareId: "f",
                name: "photos.zip",
                size: 300_000_000,
                senderName: "Anna",
                state: .unavailable(reason: .senderOffline)
            )),
            offer("g4", "Ben", Mockup.ben, 56, fileCard(
                shareId: "g",
                name: "song.mp3",
                size: 6_000_000,
                senderName: "Ben",
                downloadBlock: .unavailable(reason: .noRelay)
            )),
        ]
    }

    /// A program, for the warning before it is downloaded.
    static func risky() -> ChatMessage {
        offer("f4", "Jonas", Mockup.jonas, 57, fileCard(shareId: "r", name: "setup.exe", size: 4_000_000, senderName: "Jonas", risky: true))
    }

    /// Files as the pickers hand them over: one over 2 GB and two that can be shared.
    static func picked() -> [PickedFile] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mockup-picked", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = ["holiday-clip.mp4", "raid-recording.mov"].map { name -> PickedFile in
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: Data(count: 1024))
            }
            return PickedFile(source: url, name: name, size: 1024)
        }
        return [PickedFile(source: folder.appendingPathComponent("backup.iso"), name: "backup.iso", size: 3_000_000_000)] + files
    }
}
#endif
