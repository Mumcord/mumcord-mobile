// SPDX-License-Identifier: AGPL-3.0-only

import CoreVideo
import Metal
import XCTest

@testable import Mumcord

/// The system's picture-in-picture window of a watched stream (FR-5.76): the pictures it gets
/// and how its end is read. The window itself only opens on a device or in the simulator's
/// background, which a unit test cannot reach.
final class PictureInPictureTests: XCTestCase {
    /// A 4 x 2 I420 picture with rows longer than the picture, as decoders deliver them.
    private let y: [UInt8] = [1, 2, 3, 4, 0, 0, 5, 6, 7, 8, 0, 0]
    private let u: [UInt8] = [20, 21, 0]
    private let v: [UInt8] = [30, 31, 0]

    private func withPicture<Result>(_ body: (I420Planes) -> Result) -> Result {
        y.withUnsafeBufferPointer { y in
            u.withUnsafeBufferPointer { u in
                v.withUnsafeBufferPointer { v in
                    body(I420Planes(
                        width: 4,
                        height: 2,
                        y: y.baseAddress!,
                        u: u.baseAddress!,
                        v: v.baseAddress!,
                        strideY: 6,
                        strideU: 3,
                        strideV: 3
                    ))
                }
            }
        }
    }

    func testAnI420PictureBecomesTheSameNV12Picture() throws {
        let feed = PictureInPictureFeed()
        let pixels = try XCTUnwrap(withPicture(feed.nv12Buffer))
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(pixels), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        XCTAssertEqual(CVPixelBufferGetWidth(pixels), 4)
        XCTAssertEqual(CVPixelBufferGetHeight(pixels), 2)
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 0)).assumingMemoryBound(to: UInt8.self)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        XCTAssertEqual((0..<4).map { luma[$0] }, [1, 2, 3, 4])
        XCTAssertEqual((0..<4).map { luma[lumaStride + $0] }, [5, 6, 7, 8])
        let chroma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(pixels, 1)).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual((0..<4).map { chroma[$0] }, [20, 30, 21, 31], "U and V side by side, U first")
        let matrix = CVBufferCopyAttachment(pixels, kCVImageBufferYCbCrMatrixKey, nil) as? String
        XCTAssertEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String, "BT.601, as the decoders deliver")
    }

    func testAPictureOfAnotherSizeGetsABufferOfThatSize() throws {
        let feed = PictureInPictureFeed()
        _ = try XCTUnwrap(withPicture(feed.nv12Buffer))
        let bigger = [UInt8](repeating: 16, count: 8 * 4)
        let chroma = [UInt8](repeating: 128, count: 4 * 2)
        let pixels = try bigger.withUnsafeBufferPointer { y in
            try chroma.withUnsafeBufferPointer { c in
                try XCTUnwrap(feed.nv12Buffer(I420Planes(
                    width: 8,
                    height: 4,
                    y: y.baseAddress!,
                    u: c.baseAddress!,
                    v: c.baseAddress!,
                    strideY: 8,
                    strideU: 4,
                    strideV: 4
                )))
            }
        }
        XCTAssertEqual(CVPixelBufferGetWidth(pixels), 8)
        XCTAssertEqual(CVPixelBufferGetHeight(pixels), 4)
    }

    func testTheLastPictureIsReadBackForTheWindow() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice(), "the simulator has Metal")
        let picture = VideoPicture()
        func plane(_ width: Int, _ height: Int, _ bytes: [UInt8]) throws -> MTLTexture {
            let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
            description.storageMode = .shared
            let texture = try XCTUnwrap(device.makeTexture(descriptor: description))
            bytes.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width)
            }
            return texture
        }
        picture.planes = [try plane(4, 2, [1, 2, 3, 4, 5, 6, 7, 8]), try plane(2, 1, [20, 21]), try plane(2, 1, [30, 31])]
        picture.size = CGSize(width: 4, height: 2)
        var read: (y: [UInt8], u: [UInt8], v: [UInt8])?
        picture.withPlanes { planes in
            read = (
                Array(UnsafeBufferPointer(start: planes.y, count: 8)),
                Array(UnsafeBufferPointer(start: planes.u, count: 2)),
                Array(UnsafeBufferPointer(start: planes.v, count: 2))
            )
        }
        XCTAssertEqual(read?.y, [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(read?.u, [20, 21])
        XCTAssertEqual(read?.v, [30, 31])

        var called = false
        VideoPicture().withPlanes { _ in called = true }
        XCTAssertFalse(called, "nothing before the first picture")
    }

    func testClosingTheWindowStopsWatchingButGoingBackToTheAppDoesNot() {
        var ending = PictureInPictureEnding()
        ending.started()
        XCTAssertTrue(ending.stopped(appActive: false), "closed in the background")

        ending.started()
        ending.restored()
        XCTAssertFalse(ending.stopped(appActive: false), "its button back to the app")

        ending.started()
        XCTAssertFalse(ending.stopped(appActive: true), "the app was opened again")
    }
}
