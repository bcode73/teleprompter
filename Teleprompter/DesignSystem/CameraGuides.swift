import CoreMotion
import Observation
import SwiftUI
import TeleprompterCore

/// The level indicator's reading, as drawn on screen.
struct CameraLevelReading: Equatable {
    /// Clockwise degrees to turn a horizontal line onto the horizon.
    let horizonAngle: Double
    /// The level orientation nearest to it (a multiple of 90).
    let referenceAngle: Double
    var tilt: Double { horizonAngle - referenceAngle }
    var isLevel: Bool { abs(tilt) <= DeviceLevel.tolerance }

    init(horizonAngle: Double, referenceAngle: Double) {
        self.horizonAngle = horizonAngle
        self.referenceAngle = referenceAngle
    }

    /// From a gravity reading, for the interface's current orientation.
    @MainActor
    init(_ level: DeviceLevel) {
        let angle = level.horizonAngle(interfaceRollDegrees: Self.interfaceRollDegrees)
        self.init(horizonAngle: angle, referenceAngle: (angle / 90).rounded() * 90)
    }

    /// The roll at which the interface is upright (see `DeviceLevel`).
    @MainActor
    private static var interfaceRollDegrees: Double {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        case .portraitUpsideDown: return 180
        default: return 0
        }
    }
}

/// Reads the device's tilt for a level indicator, only while it's shown.
@MainActor
@Observable
final class DeviceLevelMonitor {
    private(set) var reading: CameraLevelReading?
    @ObservationIgnored private let motion = CMMotionManager()

    func setActive(_ active: Bool) {
        guard active, motion.isDeviceMotionAvailable else {
            motion.stopDeviceMotionUpdates()
            reading = nil
            return
        }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            MainActor.assumeIsolated {
                self?.update(DeviceLevel(gravityX: gravity.x, gravityY: gravity.y, gravityZ: gravity.z))
            }
        }
    }

    private func update(_ level: DeviceLevel?) {
        guard let level else {
            if reading != nil { reading = nil }
            return
        }
        let new = CameraLevelReading(level)
        // Small changes aren't visible; skip them to keep redraws down.
        if let reading, abs(reading.horizonAngle - new.horizonAngle) < 0.15, reading.referenceAngle == new.referenceAngle { return }
        reading = new
    }
}

/// A horizon line that turns yellow when the camera is level. Shown only
/// when within 20° of level, like a spirit level.
struct LevelIndicator: View {
    let level: CameraLevelReading?

    var body: some View {
        if let level, abs(level.tilt) <= 20 {
            let colour = level.isLevel ? Color.yellow : Color.white
            ZStack {
                HStack(spacing: 76) {
                    Capsule().frame(width: 24, height: 1.5)
                    Capsule().frame(width: 24, height: 1.5)
                }
                .foregroundStyle(colour.opacity(0.9))
                .rotationEffect(.degrees(level.referenceAngle))
                Capsule()
                    .fill(colour)
                    .frame(width: level.isLevel ? 124 : 66, height: 1.5)
                    .rotationEffect(.degrees(level.horizonAngle))
            }
            .shadow(color: .black.opacity(0.5), radius: 1)
            .animation(.easeOut(duration: 0.12), value: level)
            .accessibilityHidden(true)
        }
    }
}

/// The yellow square where the camera is focusing.
struct FocusSquare: View {
    @State private var appeared = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(Color.yellow, lineWidth: 1.5)
            .frame(width: 76, height: 76)
            .scaleEffect(appeared ? 1 : 1.35)
            .opacity(appeared ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { appeared = true }
            }
            .accessibilityHidden(true)
    }
}

/// The video preview's framing aids: a shape for where the video will be
/// posted (the area outside it dimmed) and a rule-of-thirds grid. Drawn on
/// screen only; the recording keeps the camera's whole frame.
struct VideoFrameGuides: View {
    let guide: VideoFrameGuide
    let showsGrid: Bool
    /// Width divided by height of the recorded video, as it's shown.
    let videoAspect: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let view = CGRect(origin: .zero, size: proxy.size)
            let video = Self.filledRect(aspect: videoAspect, in: proxy.size)
            let shape = guide.rect(inWidth: video.width, height: video.height).map {
                CGRect(x: video.minX + $0.x, y: video.minY + $0.y, width: $0.width, height: $0.height)
            }
            let gridArea = (shape ?? video).intersection(view)
            ZStack {
                if let shape {
                    Path { path in
                        path.addRect(view)
                        path.addRect(shape)
                    }
                    .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                    Rectangle()
                        .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.75)
                        .frame(width: shape.width, height: shape.height)
                        .position(x: shape.midX, y: shape.midY)
                }
                if showsGrid, !gridArea.isEmpty {
                    Path { path in
                        for step in 1...2 {
                            let x = gridArea.minX + gridArea.width * CGFloat(step) / 3
                            path.move(to: CGPoint(x: x, y: gridArea.minY))
                            path.addLine(to: CGPoint(x: x, y: gridArea.maxY))
                            let y = gridArea.minY + gridArea.height * CGFloat(step) / 3
                            path.move(to: CGPoint(x: gridArea.minX, y: y))
                            path.addLine(to: CGPoint(x: gridArea.maxX, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Where a video of `aspect` lands when it fills a view of `size` (as
    /// the preview draws it), possibly extending past the edges.
    static func filledRect(aspect: CGFloat, in size: CGSize) -> CGRect {
        guard aspect > 0, size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: size) }
        let width = max(size.width, size.height * aspect)
        let height = width / aspect
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}
