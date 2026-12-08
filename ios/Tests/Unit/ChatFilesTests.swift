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

/// The pure rules of the file cards and the chosen files, as on Android (`ChatFilesTest`).
final class ChatFilesTests: XCTestCase {
    func testAChangedCardReplacesTheOneOfItsMessage() {
        let card = fileCard()
        let local = ChatLocal(chat: lobby, messages: [offer(card), chatMessage(id: "2", chat: lobby)])
        let changed = local.fileCardChanged(fileCard(state: .checking))
        XCTAssertEqual(changed.messages[0].file?.state, .checking)
        XCTAssertEqual(changed.messages[1], local.messages[1])
        XCTAssertEqual(local.fileCardChanged(fileCard(shareId: "other")), local, "a card of another chat changes nothing")
    }

    func testASentChipLeavesTheFieldAndACheckingOneIsNotReady() {
        let chip = FileChip(id: 7, name: "a.mp4", size: 10, state: .ready)
        var local = ChatLocal(chat: lobby)
        local.attached = [AttachedFile(key: 1, name: "a.mp4", size: 10, phase: .chip(chip))]
        XCTAssertTrue(local.filesReady)
        let checking = local.fileChipChanged(FileChip(id: 7, name: "a.mp4", size: 10, state: .checking(done: 1, total: 2)))
        XCTAssertFalse(checking.attached[0].ready)
        XCTAssertTrue(local.fileChipChanged(FileChip(id: 7, name: "a.mp4", size: 10, state: .sent)).attached.isEmpty)
    }

    func testDownloadIsOfferedOnlyWithoutABlock() {
        XCTAssertTrue(fileCard().canDownload)
        XCTAssertTrue(fileCard(state: .cancelled).canDownload)
        XCTAssertFalse(fileCard(own: true).canDownload)
        XCTAssertFalse(fileCard(downloadBlock: .anotherDownload).canDownload)
        XCTAssertFalse(fileCard(state: .done).canDownload)
        XCTAssertTrue(fileCard(state: .queued(position: 2)).downloading)
    }

    func testTheTypeAndTheShortChecksumAreWrittenAsOnTheDesktop() {
        XCTAssertEqual(fileTypeLabel("design-v3.fig"), "FIG")
        XCTAssertEqual(fileTypeLabel("README"), "")
        XCTAssertEqual(shortChecksum("3f9a" + String(repeating: "0", count: 56) + "c21e"), "3f9a…c21e")
    }

    func testPickedFilesStopAtTenAndTooLargeOnesAreNotCopied() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let files = (1...11).map { PickedFile(source: url, name: "\($0).bin", size: $0 == 1 ? maxSharedFileBytes + 1 : 1) }
        let (state, toCopy, tooMany) = ChatLocal(chat: lobby).filesPicked(files, firstKey: 100)
        XCTAssertEqual(state.attached.count, maxAttachedFiles)
        XCTAssertEqual(state.attached[0].phase, .tooLarge)
        XCTAssertEqual(toCopy.count, maxAttachedFiles - 1)
        XCTAssertTrue(tooMany)
    }

    func testReadyFilesCanBeSentWithoutTextAndTheSheetsFollowTheQuestions() throws {
        let events: [BridgeEvent] = [
            .connectionChanged(state: .connecting),
            .connectionChanged(state: .connected),
            .serverSynced(server: mockupServer()),
        ]
        let session = events.reduce(SessionState()) { state, event in state.fold(event) }
        var local = ChatLocal(chat: lobby, messages: [offer(fileCard(shareId: "a"))])
        local.attached = [AttachedFile(key: 1, name: "a", size: 1, phase: .chip(FileChip(id: 1, name: "a", size: 1, state: .ready)))]
        local.downloadAsk = "a"
        local.onMobileData = true
        let state = try XCTUnwrap(chatUiState(session: session, local: local, serverName: "Nordlicht", calendar: .current))
        XCTAssertTrue(state.canSend)
        XCTAssertEqual(state.sheet, .downloadFile(fileCard(shareId: "a"), onMobileData: true))
    }

    func testAnOwnCardSaysHowLongItIsSharedAndWhoDownloadedIt() {
        let share = OwnShare(active: true, endReason: nil, downloadedBy: ["Anna", "Ben"], sendingTo: "Mira", sendingPercent: 41, waiting: 1)
        let card = fileCard(own: true, share: share, expiresAtMs: 23 * 60 * 60 * 1000)
        XCTAssertEqual(card.ownStatus(nowMs: 0), "Shared · expires in 23 h · 2 downloaded · Sending to Mira · 41 % · 1 waiting")
    }
}
