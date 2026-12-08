// SPDX-License-Identifier: AGPL-3.0-only

import AVFoundation
import AVKit
import CoreMedia
import CoreVideo
import UIKit

/// The system's picture-in-picture window for the opened stream (FR-5.76): while a stream is
/// open (full screen, mini window or the right column), leaving the app moves it into the small
/// window of the system, where it goes on playing. Closing that window stops watching; its
/// button back to the app keeps the stream open. As on Android, the window shows only the
/// picture.
///
/// The window shows an `AVSampleBufferDisplayLayer` (`PictureInPictureLayerView`) that lies over
/// the opened stream's picture and gets the same pictures (`PictureInPictureFeed`), so the
/// system has a picture to start with. Drawing with Metal stops in the background (iOS ends an
/// app that uses the GPU there); the display layer is drawn by the system, so the stream view
/// goes on taking pictures for it while the window is shown, without drawing them itself.
@MainActor
final class StreamPictureInPicture: NSObject {
    /// Posted when `active` changes, for the stream views that take the pictures.
    static let changed = Notification.Name("app.mumcord.mobile.picture-in-picture")

    /// The pictures of the opened stream go here.
    let feed = PictureInPictureFeed()
    /// The system window shows the stream.
    private(set) var active = false
    /// The window opened or closed; the stream is watched meanwhile although the app is in the
    /// background.
    var onActiveChange: (Bool) -> Void = { _ in }
    /// The user closed the window instead of going back to the app: the stream closes.
    var onClosed: () -> Void = {}

    private var controller: AVPictureInPictureController?
    private weak var layer: AVSampleBufferDisplayLayer?
    private var ending = PictureInPictureEnding()
    private let isAppActive: () -> Bool

    init(isAppActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active }) {
        self.isAppActive = isAppActive
        super.init()
    }

    /// The opened stream's view came on screen with `layer`: leaving the app now opens the
    /// window, where the system allows it.
    func attach(_ layer: AVSampleBufferDisplayLayer) {
        guard layer !== self.layer else { return }
        self.layer = layer
        feed.setRenderer(layer.sampleBufferRenderer)
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        // A live stream: no skipping, no seeking.
        controller.requiresLinearPlayback = true
        self.controller = controller
    }

    /// The view of `layer` left the screen (the stream closed or moved to another view).
    func detach(_ layer: AVSampleBufferDisplayLayer) {
        guard layer === self.layer else { return }
        self.layer = nil
        feed.setRenderer(nil)
        controller?.stopPictureInPicture()
        controller = nil
    }

    private func setActive(_ active: Bool) {
        guard active != self.active else { return }
        self.active = active
        onActiveChange(active)
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}

extension StreamPictureInPicture: AVPictureInPictureControllerDelegate {
    // Active from the start on, before the app reaches the background: the opened stream must
    // not be stopped on the way into the window.
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            ending.started()
            setActive(true)
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        MainActor.assumeIsolated {
            AppLog.write("picture in picture did not start: \((error as NSError).code)")
            setActive(false)
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        MainActor.assumeIsolated { ending.restored() }
        // The stream is still open in the app: its view is where the window goes back to.
        completionHandler(true)
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            let closed = ending.stopped(appActive: isAppActive())
            setActive(false)
            if closed { onClosed() }
        }
    }
}

extension StreamPictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    // A live stream that always plays: the window has no pause and nothing to seek.

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }
}

/// How a shown window ended: the user went back to the app (its button, or opening the app),
/// which keeps the stream open, or closed the window, which stops watching as on Android.
struct PictureInPictureEnding {
    private var restoring = false

    mutating func started() {
        restoring = false
    }

    /// The system asked the app to show the stream again: the user is going back to the app.
    mutating func restored() {
        restoring = true
    }

    /// The window is gone; returns whether the user closed it.
    mutating func stopped(appActive: Bool) -> Bool {
        defer { restoring = false }
        return !restoring && !appActive
    }
}

/// The layer the system's window shows; it lies over the opened stream's Metal picture and
/// shows the same pictures, letterboxed. Transparent until its first picture, so the stream's
/// last picture shows through.
final class PictureInPictureLayerView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        // The layer class is set above, so the cast always holds.
        layer as! AVSampleBufferDisplayLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        displayLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not used from a storyboard")
    }
}

/// Copies the opened stream's I420 pictures into NV12 pixel buffers from a pool and hands them
/// to the window's layer, to be shown at once. Called on the render queue only (`push`); the
/// renderer is set on the main thread. The pool and the format are made again only when the
/// picture's size changes.
final class PictureInPictureFeed: @unchecked Sendable {
    private let lock = NSLock()
    /// Where the pictures go; nil while no stream view takes part.
    private var renderer: AVSampleBufferVideoRenderer?

    // Render queue only.
    private var pool: CVPixelBufferPool?
    private var format: CMVideoFormatDescription?
    private var size = (width: 0, height: 0)

    func setRenderer(_ renderer: AVSampleBufferVideoRenderer?) {
        lock.withLock { self.renderer = renderer }
    }

    /// Whether a renderer takes pictures now.
    var attached: Bool {
        lock.withLock { renderer != nil }
    }

    /// One I420 picture (BT.601 limited range); its planes are only read during the call.
    func push(_ frame: I420Planes) {
        guard let renderer = lock.withLock({ renderer }),
              let pixels = nv12Buffer(frame),
              let sample = sampleBuffer(pixels)
        else { return }
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    /// The picture as an NV12 buffer of the pool, or nil when none could be made.
    func nv12Buffer(_ frame: I420Planes) -> CVPixelBuffer? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        if size.width != frame.width || size.height != frame.height || pool == nil {
            pool = makePool(width: frame.width, height: frame.height)
            format = nil
            size = (frame.width, frame.height)
        }
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made) == kCVReturnSuccess, let pixels = made else {
            return nil
        }
        CVBufferSetAttachment(pixels, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        CVBufferSetAttachment(pixels, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_SMPTE_C, .shouldPropagate)
        CVBufferSetAttachment(pixels, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        guard CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(pixels, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(pixels, 1)
        else { return nil }
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)
        let lumaRows = luma.assumingMemoryBound(to: UInt8.self)
        for row in 0..<frame.height {
            (lumaRows + row * lumaStride).update(from: frame.y + row * frame.strideY, count: frame.width)
        }
        let chromaRows = chroma.assumingMemoryBound(to: UInt8.self)
        for row in 0..<frame.chromaHeight {
            let out = chromaRows + row * chromaStride
            let u = frame.u + row * frame.strideU
            let v = frame.v + row * frame.strideV
            for column in 0..<frame.chromaWidth {
                out[2 * column] = u[column]
                out[2 * column + 1] = v[column]
            }
        }
        return pixels
    }

    private func sampleBuffer(_ pixels: CVPixelBuffer) -> CMSampleBuffer? {
        if format == nil {
            var made: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels, formatDescriptionOut: &made)
            format = made
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixels,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        ) == noErr, let sample else { return nil }
        // Shown as it comes, without a clock of its own: the stream is live.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }
        return sample
    }

    private func makePool(width: Int, height: Int) -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool)
        return pool
    }
}

/// The three planes of one I420 picture, read in place.
struct I420Planes {
    let width: Int
    let height: Int
    let y: UnsafePointer<UInt8>
    let u: UnsafePointer<UInt8>
    let v: UnsafePointer<UInt8>
    let strideY: Int
    let strideU: Int
    let strideV: Int

    var chromaWidth: Int { (width + 1) / 2 }
    var chromaHeight: Int { (height + 1) / 2 }
}

extension VideoFrame {
    var planes: I420Planes {
        I420Planes(width: width, height: height, y: y, u: u, v: v, strideY: strideY, strideU: strideU, strideV: strideV)
    }
}
