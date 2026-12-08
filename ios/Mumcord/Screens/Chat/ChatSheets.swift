// SPDX-License-Identifier: AGPL-3.0-only

import MumcordBridge
import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let maxZoom: CGFloat = 5

/// The sheet over the chat and the full-screen picture, whichever is open, and the system's
/// photo library and camera when the user adds a picture, its file and photo pickers when the
/// user shares files, and its viewer and share sheet for a downloaded file. The camera is explained before the
/// system asks for it, as for the QR scanner; the photo library works without it.
struct ChatOverlays: View {
    let state: ChatUiState
    let actions: ChatController
    let loader: ChatImageLoader
    @State private var pickingPhoto = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var takingPhoto = false
    @State private var pickingFiles = false
    @State private var pickingMedia = false
    @State private var pickedMedia: [PhotosPickerItem] = []
    @State private var preview: URL?
    @State private var saving: FileRequest?
    /// The camera explanation before "Take photo", while the camera is not allowed.
    @State private var photoQuestion: CameraPermission?
    @Environment(\.cameraGateway) private var camera

    var body: some View {
        ZStack {
            // Keeps this layer as large as the screen without taking any touch.
            Color.clear.allowsHitTesting(false)
            switch state.sheet {
            case .gifs(let favourites):
                GifFavouritesSheet(favourites: favourites, actions: actions, loader: loader)
            case .imageSource(let files, let unavailable, let onMobileData):
                ImageSourceSheet(
                    files: files,
                    filesUnavailable: unavailable,
                    onMobileData: onMobileData,
                    onLibrary: pickPhoto,
                    onCamera: takePhoto,
                    onFiles: {
                        actions.dismissSheet()
                        pickingFiles = true
                    },
                    onMediaFiles: {
                        actions.dismissSheet()
                        pickingMedia = true
                    },
                    onDismiss: actions.dismissSheet
                )
            case .downloadFile(let card, let onMobileData):
                DownloadFileSheet(card: card, onMobileData: onMobileData, actions: actions)
            case .openRiskyFile(let card):
                OpenRiskyFileSheet(card: card, actions: actions)
            case .linkWarning(let link):
                LinkWarningSheet(link: link, actions: actions)
            case .messageActions(let message, let edit, let quick):
                MessageActionsSheet(message: message, edit: edit, quick: quick, actions: actions)
            case .emojiPicker(let message, let query, let results, let recent, let catalog, let tone, let toneNames):
                EmojiPickerSheet(
                    message: message,
                    query: query,
                    results: results,
                    recent: recent,
                    catalog: catalog,
                    tone: tone,
                    toneNames: toneNames,
                    actions: actions
                )
            case .reactions(let message, let names):
                ReactionsSheet(message: message, names: names, actions: actions)
            case .deleteMessage(let message, let busy):
                DeleteMessageSheet(message: message, busy: busy, actions: actions)
            case nil:
                EmptyView()
            }
            if let viewer = state.viewer {
                ImageViewer(source: viewer, loader: loader, onClose: actions.closeViewer)
            }
            if let photoQuestion {
                CameraSheet(
                    reason: Strings.cameraReasonPhoto,
                    blocked: photoQuestion == .denied,
                    onContinue: askForCamera,
                    onOpenSettings: {
                        self.photoQuestion = nil
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    },
                    onDismiss: { self.photoQuestion = nil }
                )
            }
        }
        .onChange(of: state.urlToOpen, initial: true) { _, address in
            guard let address else { return }
            // The address was checked by the engine (http or https with a host); it goes to
            // the system, which opens the user's browser. Nothing is loaded inside the app.
            if let url = browserURL(address) { UIApplication.shared.open(url) }
            actions.urlOpened()
        }
        // The system's photo picker runs outside the app and hands over only the picture the
        // user chose, so it needs no permission.
        .photosPicker(isPresented: $pickingPhoto, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                let bytes = try? await item.loadTransferable(type: Data.self)
                let image = await Task.detached { bytes.flatMap(readPickedImage) }.value
                deliver(image)
            }
        }
        // The system's file picker lends the chosen files; they are copied into the app at once.
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): actions.filesPicked(urls.map(pickedFile))
            case .failure(let error): AppLog.write("the file picker failed: \(type(of: error))")
            }
        }
        .photosPicker(
            isPresented: $pickingMedia,
            selection: $pickedMedia,
            maxSelectionCount: maxAttachedFiles,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: pickedMedia) { _, items in
            guard !items.isEmpty else { return }
            pickedMedia = []
            Task {
                var files: [PickedFile] = []
                for item in items {
                    if let media = try? await item.loadTransferable(type: PickedMedia.self) {
                        files.append(pickedFile(media.url))
                    } else {
                        actions.imageUnreadable()
                    }
                }
                actions.filesPicked(files)
            }
        }
        .onChange(of: state.fileRequest, initial: true) { _, request in
            guard let request else { return }
            switch request.kind {
            // Quick Look shows the file inside the app; its share button opens it in another app.
            case .open: preview = URL(fileURLWithPath: request.path)
            case .save: saving = request
            }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { old, new in
            if old != nil, new == nil { actions.fileRequestDone() }
        }
        .sheet(item: $saving, onDismiss: { if state.fileRequest != nil { actions.fileRequestDone() } }) { request in
            FileShareSheet(url: URL(fileURLWithPath: request.path)) { completed in
                saving = nil
                actions.fileRequestDone(completed ? .fileSaved : nil)
            }
            .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { photo in
                takingPhoto = false
                guard let photo else { return }
                Task {
                    let image = await Task.detached { readCameraPhoto(photo) }.value
                    deliver(image)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func pickPhoto() {
        actions.dismissSheet()
        pickingPhoto = true
    }

    private func takePhoto() {
        actions.dismissSheet()
        if !CameraPicker.available {
            // A device without a camera.
            actions.imageUnreadable()
            return
        }
        let permission = camera.permission()
        if permission == .granted {
            takingPhoto = true
        } else {
            photoQuestion = permission
        }
    }

    /// Lets the system ask; the photo is taken once the camera is allowed.
    private func askForCamera() {
        photoQuestion = nil
        camera.request { granted in
            if granted {
                Task { @MainActor in takingPhoto = true }
            }
        }
    }

    private func deliver(_ image: PickedImage?) {
        if let image {
            actions.sendImage(bytes: image.bytes, mime: image.mime)
        } else {
            actions.imageUnreadable()
        }
    }
}

/// GIF favourites (mockup `08-gif-favourites`): a grid of the saved GIFs. Tapping one sends it,
/// the star takes it out of the favourites. There is no search.
private struct GifFavouritesSheet: View {
    let favourites: [GifFavourite]
    let actions: ChatController
    let loader: ChatImageLoader
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        SheetOverlay(title: Strings.gifTitle, onDismiss: actions.dismissSheet) {
            ForEach(Array(stride(from: 0, to: favourites.count, by: 2)), id: \.self) { start in
                HStack(spacing: MumcordSpace.s2) {
                    tile(start)
                    if start + 1 < favourites.count {
                        tile(start + 1)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
            ParagraphText(Strings.gifHint, style: .caption, color: theme.colors.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, MumcordSpace.s1)
        }
        .accessibilityIdentifier("gif-sheet")
    }

    private func tile(_ index: Int) -> some View {
        let url = favourites[index].url
        return MumcordGifTile(
            label: Strings.gifItem(index + 1),
            tag: Strings.chatGifWord,
            removeLabel: Strings.gifRemove,
            action: { actions.sendGif(url) },
            onRemove: { actions.removeGif(url) }
        ) {
            ChatTileImage(source: .remote(url: url, gif: true), loader: loader)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("gif-tile")
    }
}

/// What can be added to a message: a picture from the photo library or the camera, and in a
/// channel a file (FR-5.114) from the phone's files or from the photos and videos. The file rows
/// are disabled with the desktop's reason where the server offers no file sharing.
private struct ImageSourceSheet: View {
    let files: Bool
    let filesUnavailable: FileSharingUnavailable?
    let onMobileData: Bool
    let onLibrary: () -> Void
    let onCamera: () -> Void
    let onFiles: () -> Void
    let onMediaFiles: () -> Void
    let onDismiss: () -> Void
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let note = filesUnavailable?.text ?? (onMobileData ? Strings.filesMobileData : nil)
        let available = filesUnavailable == nil
        SheetOverlay(title: files ? Strings.attachTitle : Strings.imageSourceTitle, onDismiss: onDismiss) {
            MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
                MumcordListRow(title: Strings.imageSourceLibrary, icon: MumcordIcons.image, action: onLibrary)
                    .accessibilityIdentifier("image-source-library")
                MumcordListRow(title: Strings.imageSourceCamera, icon: MumcordIcons.camera, divider: true, action: onCamera)
                    .accessibilityIdentifier("image-source-camera")
                // Files are shared in channels only (FR-7.10): a private chat has no rows for them.
                if files {
                    MumcordListRow(
                        title: Strings.attachFile,
                        icon: MumcordIcons.paperclip,
                        divider: true,
                        action: available ? onFiles : nil
                    )
                    .accessibilityIdentifier("attach-file")
                    MumcordListRow(
                        title: Strings.attachMediaFile,
                        icon: MumcordIcons.image,
                        divider: true,
                        action: available ? onMediaFiles : nil
                    )
                    .accessibilityIdentifier("attach-media-file")
                }
            }
            // Why the file rows do nothing, or that a shared file is uploaded over mobile data.
            if files, let note {
                ParagraphText(note, style: .small, color: available ? theme.colors.warning : theme.colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("attach-files-note")
            }
        }
    }
}

/// A photo or video the photo picker handed over, as a file in a folder of its own in the app's
/// temporary folder; the copier moves it into the app's share folder.
private struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in try PickedMedia(keeping: received.file) }
        FileRepresentation(importedContentType: .image) { received in try PickedMedia(keeping: received.file) }
    }

    /// The picker deletes its file when the call returns, so it is copied first.
    init(keeping file: URL) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
        self.url = url
    }
}

/// The name and size of a chosen file; the system's names are untrusted and only shown.
private func pickedFile(_ url: URL) -> PickedFile {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init)
    return PickedFile(source: url, name: url.lastPathComponent, size: size)
}

/// Before a link is opened whose text names another address than the one it goes to: the real
/// address, in full, and the choice to open it or not.
private struct LinkWarningSheet: View {
    let link: SafeLink
    let actions: ChatController

    var body: some View {
        SheetOverlay(title: Strings.linkWarningTitle, onDismiss: actions.dismissSheet) {
            Paragraph(Strings.linkWarningText)
            MumcordBanner(
                // The address as the engine checked it, shown as plain characters.
                text: link.url,
                title: link.host,
                icon: MumcordIcons.alert,
                tone: .warning,
                horizontalMargin: 0
            )
            .accessibilityIdentifier("link-warning")
            MumcordButton(text: Strings.actionCancel, fullWidth: true, action: actions.dismissSheet)
            MumcordButton(text: Strings.linkWarningOpen, style: .secondary, fullWidth: true, action: actions.confirmLink)
                .accessibilityIdentifier("link-warning-open")
        }
    }
}

/// What can be done with one message: reply to it, for an own one edit and delete it, and for
/// one of somebody else report it (FR-5.142). "Edit" is left out when the message cannot be
/// edited at all (sent too long ago, nothing but a picture) and stands there without function,
/// with the reason, when the message field cannot express what the message holds.
private struct MessageActionsSheet: View {
    let message: ChatMessage
    let edit: EditAction
    let quick: [QuickEmoji]
    let actions: ChatController
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        // The name is untrusted text and shown as plain characters.
        SheetOverlay(title: Strings.chatActionsTitle(message.senderName), onDismiss: actions.dismissSheet) {
            if !quick.isEmpty {
                QuickReactionRow(messageId: message.id, quick: quick, actions: actions)
            }
            MumcordList(horizontalMargin: 0, background: theme.colors.bgHover) {
                if !message.reactions.isEmpty {
                    MumcordListRow(title: Strings.reactionsView, icon: MumcordIcons.smile, action: { actions.openReactions(message.id) })
                        .accessibilityIdentifier("message-action-view-reactions")
                }
                MumcordListRow(
                    title: Strings.chatReplyAction,
                    icon: MumcordIcons.message,
                    divider: !message.reactions.isEmpty,
                    action: { actions.startReply(message) }
                )
                .accessibilityIdentifier("message-action-reply")
                switch edit {
                case .offered:
                    MumcordListRow(title: Strings.chatEdit, icon: MumcordIcons.edit, divider: true, action: { actions.startEdit(message.id) })
                        .accessibilityIdentifier("message-action-edit")
                case .unsupported:
                    MumcordListRow(title: Strings.chatEdit, subtitle: Strings.chatEditUnsupported, icon: MumcordIcons.edit, divider: true)
                        .accessibilityAddTraits(.isStaticText)
                        .accessibilityIdentifier("message-action-edit")
                case .hidden:
                    EmptyView()
                }
                if message.canDelete {
                    MumcordListRow(title: Strings.chatDelete, icon: MumcordIcons.trash, divider: true, action: { actions.askDelete(message.id) })
                        .accessibilityIdentifier("message-action-delete")
                }
                if actions.canReport(message) {
                    MumcordListRow(
                        title: Strings.reportAction,
                        icon: MumcordIcons.alert,
                        divider: true,
                        danger: true,
                        action: { actions.report(message) }
                    )
                    .accessibilityIdentifier("message-action-report")
                }
            }
        }
        .accessibilityIdentifier("message-actions")
    }
}

/// The question before an own message is deleted, asked every time: the message, what happens,
/// and the honest limit of it. Deleting cannot be undone.
private struct DeleteMessageSheet: View {
    let message: ChatMessage
    let busy: Bool
    let actions: ChatController

    var body: some View {
        SheetOverlay(title: Strings.chatDeleteTitle, onDismiss: actions.cancelDelete) {
            // Both are untrusted text and shown as plain characters.
            MumcordReplyQuote(name: message.senderName, text: message.quote.snippet.isEmpty ? Strings.chatImageWord : message.quote.snippet)
            Paragraph(Strings.chatDeleteLead)
            MumcordBanner(text: Strings.chatDeleteWarning, icon: MumcordIcons.alert, tone: .warning, horizontalMargin: 0)
            MumcordButton(text: Strings.actionCancel, style: .secondary, fullWidth: true, action: actions.cancelDelete)
                .accessibilityIdentifier("message-delete-cancel")
            MumcordButton(text: Strings.chatDelete, style: .danger, fullWidth: true, action: actions.confirmDelete)
                .disabled(busy)
                .accessibilityIdentifier("message-delete-confirm")
        }
    }
}

/// A picture of the chat on the whole screen. Pinch to zoom, double tap to reset.
private struct ImageViewer: View {
    let source: ChatImageSource
    let loader: ChatImageLoader
    let onClose: () -> Void
    @Environment(\.mumcordTheme) private var theme
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    var body: some View {
        let scale = min(max(zoom * pinch, 1), maxZoom)
        GeometryReader { proxy in
            ChatFullImage(source: source, loader: loader, maxSize: proxy.size)
                .scaleEffect(scale)
                .offset(x: pan.width + drag.width, y: pan.height + drag.height)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .accessibilityElement()
                .accessibilityLabel(Strings.viewerTitle)
                .accessibilityAddTraits(.isImage)
        }
        .background(theme.colors.mediaBg.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            zoom = 1
            pan = .zero
        }
        .gesture(
            MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in
                    zoom = min(max(zoom * value.magnification, 1), maxZoom)
                    if zoom == 1 { pan = .zero }
                }
        )
        .simultaneousGesture(
            DragGesture()
                .updating($drag) { value, state, _ in
                    if zoom > 1 { state = value.translation }
                }
                .onEnded { value in
                    guard zoom > 1 else { return }
                    pan = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                }
        )
        .overlay(alignment: .topTrailing) {
            MumcordIconButton(icon: MumcordIcons.x, label: Strings.viewerClose, style: .tonal, action: onClose)
                .padding(MumcordSpace.s2)
                .accessibilityIdentifier("image-viewer-close")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.viewerTitle)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onClose)
        .accessibilityIdentifier("image-viewer")
    }
}
