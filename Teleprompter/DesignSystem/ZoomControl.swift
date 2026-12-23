import SwiftUI
import TeleprompterCore

/// Zoom like the built-in Camera app: lens buttons (.5, 1, 2, 3, 5), and
/// a dial with every value that slides in when you drag across them.
///
/// Tap a button to jump to that lens. Drag sideways (up and down when
/// `axis` is vertical) to zoom smoothly; the dial stays up briefly after
/// you let go. The control only reports values: the owner sets the zoom.
struct ZoomControl: View {
    let scale: ZoomScale
    let zoom: Double
    var axis: Axis = .horizontal
    /// A lens button was tapped; ramp smoothly to it.
    let onSelect: (Double) -> Void
    /// The dial moved; set this zoom right away.
    let onDrag: (Double) -> Void

    @State private var isDialing = false
    @State private var dragStartZoom: Double?
    @State private var hideTask: Task<Void, Never>?

    static let pointsPerDoubling: Double = 90
    private static let dialLength: CGFloat = 320
    private static let dialThickness: CGFloat = 62

    var body: some View {
        ZStack {
            if isDialing {
                ZoomDial(scale: scale, zoom: zoom, axis: axis)
                    .frame(
                        width: axis == .horizontal ? Self.dialLength : Self.dialThickness,
                        height: axis == .horizontal ? Self.dialThickness : Self.dialLength
                    )
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                buttons
                    .transition(.opacity)
            }
        }
        .frame(
            minWidth: axis == .horizontal ? nil : Self.dialThickness,
            minHeight: axis == .horizontal ? Self.dialThickness : nil
        )
        .contentShape(Rectangle())
        .simultaneousGesture(dialGesture)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isDialing)
        .sensoryFeedback(.selection, trigger: scale.presetReached(by: zoom))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Zoom")
        .accessibilityValue(CameraLabels.zoom(zoom))
        .accessibilityHint("Swipe up or down to change lens. Drag across the buttons to zoom smoothly.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSelect(scale.nextPreset(from: zoom, upward: true))
            case .decrement: onSelect(scale.nextPreset(from: zoom, upward: false))
            @unknown default: break
            }
        }
        .onDisappear { hideTask?.cancel() }
    }

    private var buttons: some View {
        let layout = axis == .horizontal
            ? AnyLayout(HStackLayout(spacing: 2))
            : AnyLayout(VStackLayout(spacing: 2))
        let nearest = scale.nearestPreset(to: zoom)
        return layout {
            ForEach(scale.presets, id: \.self) { preset in
                let isCurrent = nearest == preset
                Button {
                    guard !isDialing else { return }
                    onSelect(preset)
                } label: {
                    Text(isCurrent ? CameraLabels.zoom(zoom) : ZoomScale.buttonLabel(preset))
                        .font(.system(size: isCurrent ? 13 : 12, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(isCurrent ? Color.yellow : Color.white)
                        .frame(width: isCurrent ? 42 : 36, height: isCurrent ? 42 : 36)
                        .background(Circle().fill(Color.black.opacity(isCurrent ? 0.6 : 0.35)))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .background(.ultraThinMaterial.opacity(0.6), in: Capsule())
    }

    private var dialGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                hideTask?.cancel()
                if dragStartZoom == nil {
                    dragStartZoom = zoom
                    isDialing = true
                }
                let offset = axis == .horizontal ? value.translation.width : value.translation.height
                let next = scale.zoom(
                    from: dragStartZoom ?? zoom,
                    dragOffset: Double(offset),
                    pointsPerDoubling: Self.pointsPerDoubling
                )
                if abs(next - zoom) > 0.001 { onDrag(next) }
            }
            .onEnded { _ in
                dragStartZoom = nil
                hideTask?.cancel()
                hideTask = Task {
                    try? await Task.sleep(for: .seconds(1.4))
                    guard !Task.isCancelled else { return }
                    isDialing = false
                }
            }
    }
}

/// The ruler behind the zoom drag: ticks for every value, labels at the
/// lenses and round numbers, the current zoom fixed in the middle.
struct ZoomDial: View {
    let scale: ZoomScale
    let zoom: Double
    let axis: Axis

    var body: some View {
        let ticks = scale.ticks
        let current = scale.position(of: zoom, pointsPerDoubling: ZoomControl.pointsPerDoubling)
        let isHorizontal = axis == .horizontal
        ZStack {
            Capsule()
                .fill(Color.black.opacity(0.45))
                .background(.ultraThinMaterial.opacity(0.7), in: Capsule())

            Canvas { context, size in
                let length = isHorizontal ? size.width : size.height
                let thickness = isHorizontal ? size.height : size.width
                let middle = length / 2
                func point(along: CGFloat, across: CGFloat) -> CGPoint {
                    isHorizontal ? CGPoint(x: along, y: across) : CGPoint(x: across, y: along)
                }
                for tick in ticks {
                    let offset = CGFloat(scale.position(of: tick.value, pointsPerDoubling: ZoomControl.pointsPerDoubling) - current)
                    let along = middle + offset
                    guard along > 6, along < length - 6 else { continue }
                    let fade = max(0, 1 - abs(offset) / middle)
                    let tickLength: CGFloat = tick.isMajor ? 12 : 7
                    let base = thickness - 8
                    var path = Path()
                    path.move(to: point(along: along, across: base))
                    path.addLine(to: point(along: along, across: base - tickLength))
                    context.stroke(
                        path,
                        with: .color(.white.opacity(0.35 + 0.6 * fade)),
                        lineWidth: tick.isMajor ? 1.6 : 1
                    )
                    if let label = tick.label {
                        let text = Text(label)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.4 + 0.6 * fade))
                        context.draw(text, at: point(along: along, across: base - tickLength - 9))
                    }
                }
                // The fixed centre mark.
                var marker = Path()
                marker.move(to: point(along: middle, across: thickness - 4))
                marker.addLine(to: point(along: middle, across: thickness - 24))
                context.stroke(marker, with: .color(.yellow), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: isHorizontal ? .leading : .top,
                    endPoint: isHorizontal ? .trailing : .bottom
                )
            )
        }
        .overlay(alignment: .top) {
            Text(CameraLabels.zoom(zoom))
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.yellow)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.6)))
                .offset(y: -14)
                .fixedSize()
        }
    }
}
