// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import MumcordBridge
import XCTest

@testable import Mumcord

private let lobby = ChatId.channel(channelId: Mockup.lobby)

private func offer(_ card: FileCard, id: String = "offer") -> ChatMessage {
    var message = chatMessage(id: id, chat: lobby, senderName: "Anna", senderSession: ChatMockup.anna, sentAtMs: 1_000_000)
    message.file = card
    return message
}

/// A file the pickers lent the app, in a folder of the test's own.
private func pickedFile(_ name: String, size: Int64? = nil) throws -> PickedFile {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name)
    try Data(count: 16).write(to: url)
    return PickedFile(source: url, name: name, size: size ?? 16)
}

/// File sharing in the channel chat (FR-5.110 … FR-5.114) through the controller, against the
/// fake engine, as on Android (`ChatFilesControllerTest`).
@MainActor
final class ChatFilesControllerTests: XCTestCase {
    private let box = EngineBox()

    private func connected(configure: @escaping @Sendable (FakeEngine) -> Void = { _ in }) async -> ChatController {
        let store = makeStore(box, server: mockupServer(), servers: [savedServer(1, "Nordlicht")], configure: configure)
        let controller = ChatController(chats: ChatStore(session: store), backgroundFinish: { nil })
        await store.loadServers()
        await store.connectServer(1, password: nil, channelPath: [])
        await assertEventually { store.state.showsServer }
        controller.open(lobby)
        controller.setShown(true)
        controller.setResumed(true)
        await assertEventually { !controller.local.loading }
        return controller
    }

    func testTheAttachMenuSaysWhyFilesCannotBeShared() async {
        let controller = await connected { $0.files.unavailable = .noRelay }
        controller.openImageSources()
        await assertEventually { controller.local.filesUnavailable == .noRelay }
    }

    func testPickedFilesAreCopiedAndBecomeChipsAndATooLargeOneIsRefusedAtOnce() async throws {
        let controller = await connected()
        let clip = try pickedFile("clip.mp4")
        controller.filesPicked([clip, PickedFile(source: clip.source, name: "huge.iso", size: maxSharedFileBytes + 1)])
        XCTAssertEqual(controller.local.attached.map(\.phase), [.copying, .tooLarge])
        await assertEventually { controller.local.attached.first?.ready == true }
        XCTAssertTrue(controller.local.filesReady)

        controller.removeAttached(controller.local.attached[1].key)
        XCTAssertEqual(controller.local.attached.map(\.name), ["clip.mp4"])
    }

    func testAFileThatCannotBeReadSaysSoAndMoreThanTenAreRefused() async throws {
        let controller = await connected()
        controller.filesPicked([PickedFile(source: URL(fileURLWithPath: "/nonexistent/gone.pdf"), name: "gone.pdf", size: 10)])
        await assertEventually { controller.local.attached.first?.phase == .unreadable }

        let many = try (1...12).map { try pickedFile("\($0).txt") }
        controller.filesPicked(many)
        XCTAssertEqual(controller.local.attached.count, maxAttachedFiles)
        XCTAssertEqual(controller.local.notice, .tooManyFiles)
    }

    func testSendingPostsOneOfferPerFileAndTheChipsLeave() async throws {
        let controller = await connected()
        controller.filesPicked([try pickedFile("a.mp4"), try pickedFile("b.pdf")])
        await assertEventually { controller.local.attached.allSatisfy(\.ready) }
        controller.send()
        await assertEventually { controller.local.attached.isEmpty && controller.local.messages.count == 2 }
        XCTAssertEqual(controller.local.messages.compactMap(\.file?.name), ["a.mp4", "b.pdf"])
        XCTAssertTrue(controller.local.pending.isEmpty, "no text message was sent")
    }

    func testRemovingAChipDeletesItsCopy() async throws {
        let controller = await connected()
        controller.filesPicked([try pickedFile("a.mp4")])
        await assertEventually { controller.local.attached.first?.chipId != nil }
        let chipId = try XCTUnwrap(controller.local.attached.first?.chipId)
        controller.removeAttached(controller.local.attached[0].key)
        await assertEventually { self.box.engine.files.removedChips == [chipId] }
    }

    func testADownloadStartsOnlyAfterTheConfirmation() async {
        let controller = await connected()
        box.engine.receive(offer(fileCard()))
        await assertEventually { controller.local.messages.contains { $0.file != nil } }
        let card = fileCard()

        controller.askDownload(card.shareId)
        XCTAssertEqual(controller.local.downloadAsk, card.shareId)
        XCTAssertTrue(box.engine.files.downloads.isEmpty, "nothing is loaded before the confirmation")
        controller.cancelDownloadAsk()
        XCTAssertNil(controller.local.downloadAsk)

        controller.askDownload(card.shareId)
        controller.confirmDownload()
        await assertEventually { self.box.engine.files.downloads == [card.shareId] }

        box.engine.emit(.fileCardChanged(card: fileCard(state: .downloading(received: 10, bytesPerSec: 5))))
        await assertEventually { controller.local.messages.first { $0.file != nil }?.file?.downloading == true }
        controller.cancelDownload(card.shareId)
        await assertEventually { self.box.engine.files.cancelled == [card.shareId] }
    }

    func testACardThatCannotBeDownloadedAsksNothing() async {
        let controller = await connected()
        box.engine.receive(offer(fileCard(downloadBlock: .unavailable(reason: .noRelay))))
        await assertEventually { controller.local.messages.contains { $0.file != nil } }
        controller.askDownload(fileCard().shareId)
        XCTAssertNil(controller.local.downloadAsk)
    }

    func testACheckedFileIsHandedToTheSystemAndAProgramAsksOnceMore() async throws {
        let controller = await connected()
        let done = fileCard(state: .done)
        let program = fileCard(shareId: "program", name: "setup.exe", risky: true, state: .done)
        box.engine.receive(offer(done))
        box.engine.receive(offer(program, id: "program"))
        let file = try pickedFile("setup.exe")
        box.engine.files.downloaded = [done.shareId: file.source.path, program.shareId: file.source.path]
        await assertEventually { controller.local.messages.count >= 2 }

        controller.handOver(done, .save)
        await assertEventually { controller.local.fileRequest?.kind == .save }
        controller.fileRequestDone(.fileSaved)
        XCTAssertNil(controller.local.fileRequest)
        XCTAssertEqual(controller.local.notice, .fileSaved)

        controller.handOver(program, .open)
        XCTAssertEqual(controller.local.openAsk, program.shareId)
        XCTAssertNil(controller.local.fileRequest)
        controller.confirmOpen()
        await assertEventually { controller.local.fileRequest == FileRequest(kind: .open, path: file.source.path, name: "setup.exe") }

        controller.fileRequestDone()
        box.engine.files.downloaded = [:]
        controller.handOver(done, .open)
        await assertEventually { controller.local.notice == .fileGone }
    }

    func testAnOwnCardStopsSharing() async {
        let controller = await connected()
        controller.stopSharing("d")
        await assertEventually { self.box.engine.files.stopped == ["d"] }
    }
}
