import SwiftUI

/// Film-style artwork for the Studio home, drawn in code: graded skies,
/// out-of-focus city lights, an anamorphic flare, grain, letterbox bars and
/// a viewfinder readout. Fixed seeds keep every frame identical between
/// launches.
enum CinematicScene {
    /// Night street: deep teal shadows, amber and teal bokeh, a blue flare.
    case night
    /// Golden hour: warm sky, low sun, layered hills.
    case goldenHour
    /// Dark stage with a soft key light, for the prompter.
    case stage

    var sky: [Gradient.Stop] {
        switch self {
        case .night:
            return [
                .init(color: Color(red: 0.02, green: 0.07, blue: 0.10), location: 0),
                .init(color: Color(red: 0.03, green: 0.17, blue: 0.20), location: 0.55),
                .init(color: Color(red: 0.32, green: 0.16, blue: 0.08), location: 1)
            ]
        case .goldenHour:
            return [
                .init(color: Color(red: 0.16, green: 0.06, blue: 0.10), location: 0),
                .init(color: Color(red: 0.62, green: 0.22, blue: 0.12), location: 0.5),
                .init(color: Color(red: 0.98, green: 0.62, blue: 0.28), location: 0.78),
                .init(color: Color(red: 0.35, green: 0.12, blue: 0.08), location: 1)
            ]
        case .stage:
            return [
                .init(color: Color(red: 0.03, green: 0.03, blue: 0.06), location: 0),
                .init(color: Color(red: 0.08, green: 0.07, blue: 0.16), location: 0.6),
                .init(color: Color(red: 0.02, green: 0.02, blue: 0.04), location: 1)
            ]
        }
    }
}

/// The full picture behind a home tile.
struct CinematicBackdrop: View {
    let scene: CinematicScene

    var body: some View {
        ZStack {
            LinearGradient(stops: scene.sky, startPoint: .top, endPoint: .bottom)
            switch scene {
            case .night:
                BokehField(seed: 7, palette: [
                    Color(red: 1.0, green: 0.68, blue: 0.30),
                    Color(red: 0.98, green: 0.45, blue: 0.20),
                    Color(red: 0.30, green: 0.85, blue: 0.85),
                    Color(red: 1.0, green: 0.85, blue: 0.60)
                ], count: 26, band: 0.35...0.95)
                AnamorphicFlare(color: Color(red: 0.35, green: 0.65, blue: 1.0), y: 0.62)
            case .goldenHour:
                SunsetLandscape()
                AnamorphicFlare(color: Color(red: 1.0, green: 0.72, blue: 0.40), y: 0.70)
            case .stage:
                RadialGradient(
                    colors: [Color(red: 0.42, green: 0.36, blue: 0.95).opacity(0.55), .clear],
                    center: UnitPoint(x: 0.78, y: 0.18),
                    startRadius: 4,
                    endRadius: 180
                )
                BokehField(seed: 3, palette: [
                    Color(red: 0.55, green: 0.50, blue: 1.0),
                    Color(red: 0.85, green: 0.45, blue: 0.95)
                ], count: 10, band: 0.05...0.5)
            }
            FilmGrain(seed: 11)
                .blendMode(.overlay)
                .opacity(0.18)
            // Vignette.
            RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: 60, endRadius: 320)
        }
        .drawingGroup()
    }
}

/// Soft out-of-focus lights.
struct BokehField: View {
    let seed: UInt64
    let palette: [Color]
    let count: Int
    /// Vertical band (0 top, 1 bottom) where the lights sit.
    let band: ClosedRange<CGFloat>

    var body: some View {
        Canvas { context, size in
            var random = SeededRandom(seed: seed)
            context.addFilter(.blur(radius: 2.5))
            for _ in 0..<count {
                let x = random.next() * size.width
                let y = (band.lowerBound + random.next() * (band.upperBound - band.lowerBound)) * size.height
                let radius = 5 + random.next() * random.next() * 28
                let color = palette[Int(random.next() * CGFloat(palette.count)) % palette.count]
                let opacity = Double(0.25 + random.next() * 0.55)
                let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
                // A brighter rim, like a real lens.
                context.stroke(Path(ellipseIn: rect.insetBy(dx: 1, dy: 1)), with: .color(color.opacity(min(1, opacity + 0.25))), lineWidth: 1)
            }
        }
    }
}

/// A thin horizontal streak with a bright core, as anamorphic lenses make.
struct AnamorphicFlare: View {
    let color: Color
    /// Height of the streak, 0 top to 1 bottom.
    let y: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let centre = CGPoint(x: proxy.size.width * 0.68, y: proxy.size.height * y)
            ZStack {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.clear, color.opacity(0.85), .white.opacity(0.95), color.opacity(0.85), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: proxy.size.width * 1.1, height: 2)
                    .blur(radius: 0.6)
                Capsule()
                    .fill(color.opacity(0.35))
                    .frame(width: proxy.size.width * 0.8, height: 10)
                    .blur(radius: 6)
                Circle()
                    .fill(RadialGradient(colors: [.white, color.opacity(0.7), .clear], center: .center, startRadius: 0, endRadius: 16))
                    .frame(width: 32, height: 32)
            }
            .position(centre)
            .blendMode(.screen)
        }
    }
}

/// Low sun and three layers of hills.
private struct SunsetLandscape: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Circle()
                    .fill(RadialGradient(
                        colors: [Color(red: 1.0, green: 0.92, blue: 0.70), Color(red: 1.0, green: 0.62, blue: 0.25).opacity(0.6), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: size.width * 0.28
                    ))
                    .frame(width: size.width * 0.56, height: size.width * 0.56)
                    .position(x: size.width * 0.68, y: size.height * 0.70)
                hill(size: size, base: 0.74, amplitude: 0.08, phase: 0.6, color: Color(red: 0.38, green: 0.14, blue: 0.12).opacity(0.85))
                hill(size: size, base: 0.82, amplitude: 0.07, phase: 2.1, color: Color(red: 0.20, green: 0.07, blue: 0.08))
                hill(size: size, base: 0.90, amplitude: 0.05, phase: 4.0, color: Color(red: 0.07, green: 0.02, blue: 0.04))
            }
        }
    }

    private func hill(size: CGSize, base: CGFloat, amplitude: CGFloat, phase: CGFloat, color: Color) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: size.height))
            let steps = 40
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let wave = sin(t * 5.2 + phase) * 0.6 + sin(t * 11.0 + phase * 1.7) * 0.4
                path.addLine(to: CGPoint(x: t * size.width, y: (base - amplitude * wave) * size.height))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
        }
        .fill(color)
    }
}

/// Fine film grain.
struct FilmGrain: View {
    let seed: UInt64

    var body: some View {
        Canvas { context, size in
            var random = SeededRandom(seed: seed)
            let dots = Int(size.width * size.height / 90)
            for _ in 0..<dots {
                let x = random.next() * size.width
                let y = random.next() * size.height
                let bright = random.next() > 0.5
                context.fill(
                    Path(CGRect(x: x, y: y, width: 1, height: 1)),
                    with: .color(bright ? .white.opacity(0.5) : .black.opacity(0.6))
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// Black bars top and bottom, framing the tile like a widescreen film.
struct LetterboxBars: View {
    var height: CGFloat = 10

    var body: some View {
        VStack(spacing: 0) {
            Color.black.frame(height: height)
            Spacer(minLength: 0)
            Color.black.frame(height: height)
        }
        .allowsHitTesting(false)
    }
}

/// Viewfinder corner marks.
struct ViewfinderCorners: View {
    var inset: CGFloat = 14
    var length: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            var path = Path()
            for corner in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                           (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
                let (x, y, dx, dy) = corner
                path.move(to: CGPoint(x: x, y: y + length * dy))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + length * dx, y: y))
            }
            context.stroke(path, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

/// Small monospaced camera readout text.
struct HUDText: View {
    let text: String
    var color: Color = .white

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .tracking(0.6)
            .foregroundStyle(color.opacity(0.9))
            .shadow(color: .black.opacity(0.6), radius: 2)
    }
}

/// A blinking red recording dot.
struct RecDot: View {
    var body: some View {
        Circle()
            .fill(Theme.recordRed)
            .frame(width: 7, height: 7)
            .phaseAnimator([1.0, 0.25]) { dot, opacity in
                dot.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.9) }
    }
}

/// Deterministic random numbers in 0..<1, so the art never changes.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    }

    mutating func next() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat(Double(state >> 11) / Double(UInt64(1) << 53))
    }
}
