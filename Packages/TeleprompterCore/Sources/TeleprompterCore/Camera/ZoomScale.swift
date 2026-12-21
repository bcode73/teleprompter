import Foundation

/// Zoom as the user sees it, like the built-in Camera app: 1 is the main
/// lens, 0.5 the ultra wide, 2, 3 or 5 the telephoto or a sensor crop.
///
/// Holds the zoom range, the lens buttons and the ticks of the zoom dial,
/// and turns a drag along the dial into a zoom factor. The dial is
/// logarithmic, so going from 1 to 2 takes the same distance as 2 to 4.
public struct ZoomScale: Equatable, Sendable {
    /// One mark on the dial.
    public struct Tick: Equatable, Sendable {
        public let value: Double
        /// Major ticks are longer and carry a label.
        public let isMajor: Bool
        public let label: String?
    }

    public let range: ClosedRange<Double>
    /// The quick zoom buttons, smallest first.
    public let presets: [Double]
    /// How far a device zoom factor is from what the user sees: 2 on
    /// cameras whose zoom starts at the ultra wide lens, else 1.
    public let deviceFactorPerDisplayZoom: Double

    /// A single position: no zoom.
    public static let fixed = ZoomScale(range: 1...1, presets: [1], deviceFactorPerDisplayZoom: 1)

    public init(range: ClosedRange<Double>, presets: [Double], deviceFactorPerDisplayZoom: Double = 1) {
        self.range = range
        self.presets = presets
        self.deviceFactorPerDisplayZoom = deviceFactorPerDisplayZoom
    }

    /// Builds the scale from what the camera reports.
    ///
    /// - Parameters:
    ///   - deviceMinimum: The device's smallest zoom factor.
    ///   - deviceMaximum: The device's largest zoom factor.
    ///   - lensSwitchOvers: Device zoom factors where a multi-lens camera
    ///     moves to the next lens.
    ///   - startsAtUltraWide: True when the device's zoom 1 is the ultra
    ///     wide lens (dual wide and triple cameras).
    public static func camera(
        deviceMinimum: Double,
        deviceMaximum: Double,
        lensSwitchOvers: [Double],
        startsAtUltraWide: Bool
    ) -> ZoomScale {
        let divisor = startsAtUltraWide ? (lensSwitchOvers.first ?? 2) : 1
        guard divisor > 0, deviceMaximum > 0 else { return .fixed }
        let lenses = lensSwitchOvers.map { $0 / divisor }.filter { $0 > 1.05 }
        let minimum = rounded(max(deviceMinimum, 0.01) / divisor)
        // Digital zoom up to 10x, or 5x past the longest lens, like the
        // built-in Camera app; never past what the device allows.
        let longestLens = lenses.max() ?? 1
        let cap = max(10, longestLens * 5)
        let maximum = rounded(min(deviceMaximum / divisor, cap))
        guard maximum > minimum + 0.01 else {
            return ZoomScale(range: minimum...minimum, presets: [minimum], deviceFactorPerDisplayZoom: divisor)
        }
        var presets: Set<Double> = [minimum, 1]
        for lens in lenses { presets.insert(rounded(lens)) }
        // A 2x button when no lens sits near it (a sensor crop on newer
        // phones, digital on others).
        if maximum >= 2, !presets.contains(where: { abs($0 - 2) < 0.6 && $0 != 1 }) {
            presets.insert(2)
        }
        let sorted = presets.filter { $0 >= minimum - 0.001 && $0 <= maximum + 0.001 }.sorted()
        return ZoomScale(range: minimum...maximum, presets: sorted, deviceFactorPerDisplayZoom: divisor)
    }

    public var canZoom: Bool { range.upperBound > range.lowerBound + 0.01 }

    public func clamped(_ zoom: Double) -> Double {
        min(max(zoom, range.lowerBound), range.upperBound)
    }

    public func deviceFactor(forDisplayZoom zoom: Double) -> Double {
        clamped(zoom) * deviceFactorPerDisplayZoom
    }

    public func displayZoom(forDeviceFactor factor: Double) -> Double {
        clamped(factor / deviceFactorPerDisplayZoom)
    }

    /// The button nearest to a zoom, compared on the dial's scale.
    public func nearestPreset(to zoom: Double) -> Double? {
        guard zoom > 0 else { return presets.first }
        return presets.min { abs(log2($0 / zoom)) < abs(log2($1 / zoom)) }
    }

    /// The highest button at or below a zoom, used to tick as each lens
    /// value is passed on the dial.
    public func presetReached(by zoom: Double) -> Double? {
        presets.last { $0 <= zoom + 0.005 }
    }

    /// The next button up or down from a zoom, for VoiceOver.
    public func nextPreset(from zoom: Double, upward: Bool) -> Double {
        if upward {
            return presets.first { $0 > zoom + 0.01 } ?? range.upperBound
        }
        return presets.last { $0 < zoom - 0.01 } ?? range.lowerBound
    }

    /// Distance along the dial from the smallest zoom.
    public func position(of zoom: Double, pointsPerDoubling: Double) -> Double {
        log2(clamped(zoom) / range.lowerBound) * pointsPerDoubling
    }

    /// The zoom after dragging the dial. Dragging toward the start (left,
    /// or up on a vertical dial) brings bigger numbers to the centre.
    public func zoom(from start: Double, dragOffset: Double, pointsPerDoubling: Double) -> Double {
        guard pointsPerDoubling > 0, start > 0 else { return clamped(start) }
        let value = clamped(start) * pow(2, -dragOffset / pointsPerDoubling)
        let result = clamped(value)
        // Settle exactly on a lens value when within a hair of it.
        if let preset = presets.first(where: { abs($0 - result) < 0.015 }) { return preset }
        return result
    }

    /// Dial marks: a tenth apart up to 2, then halves up to 10, then whole
    /// numbers. Buttons and round numbers past 10 get labels.
    public var ticks: [Tick] {
        guard canZoom else { return [] }
        var result: [Tick] = []
        let lowest = Int((range.lowerBound * 10).rounded(.up))
        let highest = Int((range.upperBound * 10).rounded(.down))
        for tenths in lowest...highest {
            let step: Int
            switch tenths {
            case ..<20: step = 1
            case ..<100: step = 5
            default: step = 10
            }
            let value = Double(tenths) / 10
            let isPreset = presets.contains { abs($0 - value) < 0.001 }
            guard tenths % step == 0 || isPreset else { continue }
            let isRound = tenths >= 100 && tenths % 50 == 0
            let isMajor = isPreset || isRound || tenths % 10 == 0 && tenths <= 100
            let labeled = isPreset || isRound
            result.append(Tick(value: value, isMajor: isMajor, label: labeled ? Self.shortLabel(value) : nil))
        }
        return result
    }

    /// "0.5", "1", "2.4" (no ×).
    public static func shortLabel(_ zoom: Double) -> String {
        let value = rounded(zoom)
        if abs(value - value.rounded()) < 0.05 { return String(Int(value.rounded())) }
        return String(format: "%.1f", value)
    }

    /// ".5", "1", "2": the compact text on a button that isn't selected.
    public static func buttonLabel(_ zoom: Double) -> String {
        let text = shortLabel(zoom)
        return text.hasPrefix("0.") ? String(text.dropFirst()) : text
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
