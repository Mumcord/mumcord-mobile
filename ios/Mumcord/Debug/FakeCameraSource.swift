// SPDX-License-Identifier: AGPL-3.0-only

#if DEBUG
import SwiftUI

/// A camera without a camera: it records what it is asked to do, and its picture is a drawn
/// person like the mockup's. `trouble` makes it fail as a camera would. Its pictures come at
/// once after a start, or, with `holdPictures`, only at `deliverPictures`; `interrupt` stops them
/// as the system does when it takes the camera. It sends nothing to the
/// engine. Observable, so `FakeCameraProbe` can show UI tests what it was asked to do.
@MainActor
@Observable
final class FakeCameraSource: CameraSource {
    let facings: Set<CameraFacing>
    private let onTrouble: (CameraTrouble) -> Void
    /// The camera that runs now, nil while stopped.
    private(set) var running: CameraFacing?
    /// Every start (the camera) and stop (nil), in order.
    private(set) var calls: [CameraFacing?] = []
    /// A started camera delivers no pictures until `deliverPictures`.
    var holdPictures = false
    @ObservationIgnored var onPictures: ((Bool) -> Void)?

    init(onTrouble: @escaping (CameraTrouble) -> Void = { _ in }, facings: Set<CameraFacing> = Set(CameraFacing.allCases)) {
        self.onTrouble = onTrouble
        self.facings = facings
    }

    func start(_ facing: CameraFacing) {
        running = facing
        calls.append(facing)
        if !holdPictures { onPictures?(true) }
    }

    func stop() {
        running = nil
        calls.append(nil)
        onPictures?(false)
    }

    /// The first picture of the running camera arrives.
    func deliverPictures() {
        if running != nil { onPictures?(true) }
    }

    /// The system takes the running camera (a call, another app): no pictures until
    /// `deliverPictures`.
    func interrupt() {
        if running != nil { onPictures?(false) }
    }

    func trouble(_ trouble: CameraTrouble) {
        onTrouble(trouble)
    }

    func preview() -> AnyView {
        AnyView(FakeCameraPicture())
    }
}

/// The drawn camera of a debug launch, for the UI tests, which cannot see inside the app: the
/// latest camera made, which lives on after it was let go.
@MainActor
@Observable
final class FakeCameraProbe {
    var source: FakeCameraSource?
}

/// An invisible element whose value lists every start (the camera's facing) and stop of the
/// latest drawn camera, e.g. "front,back,stop,back"; "none" before a camera was made.
struct FakeCameraProbeView: View {
    let probe: FakeCameraProbe

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel("Fake camera")
            .accessibilityValue(summary)
            .accessibilityIdentifier("fake-camera")
    }

    private var summary: String {
        guard let calls = probe.source?.calls else { return "none" }
        return calls.map { call in
            switch call {
            case .front: "front"
            case .back: "back"
            case nil: "stop"
            }
        }.joined(separator: ",")
    }
}

/// The head and shoulders of the mockup's camera picture.
private struct FakeCameraPicture: View {
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        GeometryReader { area in
            let size = area.size
            let head = CGSize(width: size.width * 0.27, height: size.height * 0.37)
            let body = CGSize(width: size.width * 0.66, height: size.height * 0.5)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: body.width / 2)
                    .fill(theme.colors.accent.opacity(0.45))
                    .frame(width: body.width, height: body.height)
                    .offset(x: (size.width - body.width) / 2, y: size.height * 0.58)
                Ellipse()
                    .fill(theme.colors.textMuted)
                    .frame(width: head.width, height: head.height)
                    .offset(x: (size.width - head.width) / 2, y: size.height * 0.2)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .clipped()
        .accessibilityElement()
        .accessibilityIdentifier("fake-camera-picture")
    }
}
#endif
