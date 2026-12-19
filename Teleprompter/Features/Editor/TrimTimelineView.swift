import SwiftUI
import TeleprompterCore

/// A filmstrip with two handles for the kept range and a playhead. Drag a
/// handle to trim; drag or tap inside the strip to move the playhead.
struct TrimTimelineView: View {
    let frames: [UIImage]
    let trim: TrimRange
    let currentTime: TimeInterval
    let onStartChange: (TimeInterval) -> Void
    let onEndChange: (TimeInterval) -> Void
    let onScrub: (TimeInterval) -> Void

    private let handleWidth: CGFloat = 16
    private let height: CGFloat = 56

    var body: some View {
        GeometryReader { proxy in
            let stripWidth = max(1, proxy.size.width - handleWidth * 2)
            let startX = x(for: trim.start, width: stripWidth)
            let endX = x(for: trim.end, width: stripWidth)

            ZStack(alignment: .topLeading) {
                filmstrip
                    .frame(width: stripWidth, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .offset(x: handleWidth)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in onScrub(time(at: value.location.x, width: stripWidth)) }
                    )

                // Dim what's cut.
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: max(0, startX - handleWidth), height: height)
                    .offset(x: handleWidth)
                    .allowsHitTesting(false)
                Rectangle()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: max(0, handleWidth + stripWidth - endX), height: height)
                    .offset(x: endX)
                    .allowsHitTesting(false)

                // Frame around the kept range.
                Rectangle()
                    .strokeBorder(Color.yellow, lineWidth: 3)
                    .frame(width: max(0, endX - startX), height: height)
                    .offset(x: startX)
                    .allowsHitTesting(false)

                // Playhead.
                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: height + 10)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .offset(x: x(for: currentTime, width: stripWidth) - 1.5, y: -5)
                    .allowsHitTesting(false)

                handle(systemImage: "chevron.compact.left")
                    .offset(x: startX - handleWidth)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in onStartChange(time(at: value.location.x, width: stripWidth)) }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Trim start")
                    .accessibilityValue(DurationFormatting.clock(trim.start))
                    .accessibilityAdjustableAction { direction in
                        onStartChange(trim.start + (direction == .increment ? 0.5 : -0.5))
                    }

                handle(systemImage: "chevron.compact.right")
                    .offset(x: endX)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                            .onChanged { value in onEndChange(time(at: value.location.x, width: stripWidth)) }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Trim end")
                    .accessibilityValue(DurationFormatting.clock(trim.end))
                    .accessibilityAdjustableAction { direction in
                        onEndChange(trim.end + (direction == .increment ? 0.5 : -0.5))
                    }
            }
            .coordinateSpace(name: Self.space)
        }
        .frame(height: height)
    }

    private static let space = "trimTimeline"

    private var filmstrip: some View {
        HStack(spacing: 0) {
            if frames.isEmpty {
                Rectangle().fill(Color.white.opacity(0.1))
            } else {
                ForEach(frames.indices, id: \.self) { index in
                    Image(uiImage: frames[index])
                        .resizable()
                        .scaledToFill()
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
            }
        }
    }

    private func handle(systemImage: String) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.yellow)
            .frame(width: handleWidth, height: height)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.black)
            }
            .contentShape(Rectangle().inset(by: -10))
    }

    /// Position of a time, in the timeline's coordinates (strip starts after
    /// the left handle).
    private func x(for time: TimeInterval, width: CGFloat) -> CGFloat {
        guard trim.assetDuration > 0 else { return handleWidth }
        let fraction = min(max(time / trim.assetDuration, 0), 1)
        return handleWidth + CGFloat(fraction) * width
    }

    private func time(at x: CGFloat, width: CGFloat) -> TimeInterval {
        let fraction = min(max((x - handleWidth) / width, 0), 1)
        return Double(fraction) * trim.assetDuration
    }
}
