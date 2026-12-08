// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI

/// Width of the mini window (`.pip`).
private let miniWidth: CGFloat = 204

/// Height of the mini window: a 16:9 picture.
private let miniHeight = miniWidth * 9 / 16

/// The mini window's distance from the edge of the tab's content.
let miniWindowMargin = MumcordSpace.s3

/// How far the mini window stays above the bottom of the tab's content: clear of the chat's
/// input bar.
let miniWindowBottom: CGFloat = 72

/// How far the mini window stays below the top of the tab's content: clear of the screens'
/// headers.
let miniWindowTop: CGFloat = 72

/// Places the mini window in `corner` of the space it floats over (mobile issue #60). The user
/// drags it with one finger; let go, it snaps to the nearest corner, which `onMove` reports. A
/// drag is no tap, so it does not open the stream. VoiceOver offers the other corners as
/// actions. The paddings keep it clear of the headers, the voice bar and the message field.
struct MiniWindowPlacement<Window: View>: View {
    let corner: MiniCorner
    let onMove: (MiniCorner) -> Void
    @ViewBuilder let window: () -> Window
    @State private var drag = CGSize.zero
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        GeometryReader { space in
            window()
                .offset(drag)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { drag = $0.translation }
                        .onEnded { value in
                            let left = corner.leading ? 0 : space.size.width - miniWidth
                            let top = corner.top ? 0 : space.size.height - miniHeight
                            drag = .zero
                            onMove(nearestCorner(
                                x: left + value.translation.width + miniWidth / 2,
                                y: top + value.translation.height + miniHeight / 2,
                                width: space.size.width,
                                height: space.size.height
                            ))
                        }
                )
                .modifier(MoveActions(corner: corner, rightToLeft: layoutDirection == .rightToLeft, onMove: onMove))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        }
        .padding(EdgeInsets(top: miniWindowTop, leading: miniWindowMargin, bottom: miniWindowBottom, trailing: miniWindowMargin))
    }

    private var alignment: Alignment {
        switch corner {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }
}

/// "Move to top left" and so on, for the three corners the window is not in.
private struct MoveActions: ViewModifier {
    let corner: MiniCorner
    let rightToLeft: Bool
    let onMove: (MiniCorner) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityActions {
                ForEach(MiniCorner.allCases.filter { $0 != corner }, id: \.self) { target in
                    Button(label(target)) { onMove(target) }
                }
            }
    }

    /// The labels name the screen's left and right; leading is the right in right-to-left text.
    private func label(_ target: MiniCorner) -> String {
        let left = target.leading != rightToLeft
        switch (target.top, left) {
        case (true, true): return Strings.streamMoveTopLeft
        case (true, false): return Strings.streamMoveTopRight
        case (false, true): return Strings.streamMoveBottomLeft
        case (false, false): return Strings.streamMoveBottomRight
        }
    }
}

/// The floating mini window (FR-5.71, `.pip`): the stream keeps playing above the chat and the
/// channels. A tap or the expand button opens it full screen; the cross stops watching.
/// `onExpand` replaces the expand action where opening needs more, such as going back to the
/// Channels column of two columns, where the stream has its place.
struct StreamMiniWindow: View {
    let stream: StreamUi
    let actions: StreamActions
    var onExpand: (() -> Void)?
    @Environment(\.mumcordTheme) private var theme

    var body: some View {
        let colors = theme.colors
        let shape = RoundedRectangle(cornerRadius: MumcordRadius.lg)
        let expand = onExpand ?? actions.expand
        Button(action: expand) {
            ZStack {
                colors.stageBg
                if stream.playing {
                    StreamPicture(videoId: stream.videoId, opened: true)
                }
                if let status = stream.openStatus {
                    StageStatus(text: status, retry: nil, small: true)
                }
            }
            .overlay(alignment: .bottomLeading) {
                LineText(stream.title, style: .captionStrong, color: colors.mediaText)
                    .padding(.horizontal, MumcordSpace.s2)
                    .padding(.vertical, 2)
                    .background(colors.mediaScrim, in: RoundedRectangle(cornerRadius: MumcordRadius.sm))
                    .padding(EdgeInsets(top: 0, leading: MumcordSpace.s2, bottom: 6, trailing: MumcordSpace.s2))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stream.title)
        .accessibilityHint(Strings.streamExpand)
        .accessibilityIdentifier("stream-mini-window")
        .overlay(alignment: .top) {
            HStack(spacing: 0) {
                MumcordLiveBadge(liveLabel: Strings.streamLive)
                    .padding(.leading, 6)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                MumcordStageButton(
                    icon: MumcordIcons.maximize,
                    label: Strings.streamExpand,
                    size: 30,
                    iconSize: 16,
                    action: expand
                )
                .accessibilityIdentifier("stream-expand")
                MumcordStageButton(icon: MumcordIcons.x, label: Strings.streamStop, size: 30, iconSize: 16, action: actions.close)
                    .accessibilityIdentifier("stream-stop")
            }
            .background(LinearGradient(colors: [colors.mediaScrim, .clear], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: miniWidth, height: miniHeight)
        .clipShape(shape)
        .overlay { shape.strokeBorder(colors.borderStrong, lineWidth: 1) }
        .tokenShadow(theme.shadows.raised, shape: shape)
    }
}
