import Foundation

/// An RGB triple used for colour offsets and channel weights.
public struct RGBVector: Codable, Hashable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let zero = RGBVector(0, 0, 0)

    public static func + (lhs: RGBVector, rhs: RGBVector) -> RGBVector {
        RGBVector(lhs.r + rhs.r, lhs.g + rhs.g, lhs.b + rhs.b)
    }

    public static func * (lhs: RGBVector, rhs: Double) -> RGBVector {
        RGBVector(lhs.r * rhs, lhs.g * rhs, lhs.b * rhs)
    }

    func clamped(to range: ClosedRange<Double>) -> RGBVector {
        RGBVector(r.clamped(to: range), g.clamped(to: range), b.clamped(to: range))
    }
}

/// Every parameter of a colour grade.
///
/// The colour part (exposure through fade) is a per-pixel transform, baked
/// into a 3D LUT by `ColorCube`. The texture part (vignette, grain,
/// sharpness, glow) depends on neighbouring pixels and is applied by the
/// app's Core Image renderer. All values are clamped to their ranges, so a
/// grade decoded from disk or combined with adjustments is always valid.
public struct ColorGrade: Codable, Hashable, Sendable {
    public static let exposureRange: ClosedRange<Double> = -2...2
    public static let unitRange: ClosedRange<Double> = -1...1
    public static let gammaRange: ClosedRange<Double> = 0.5...2
    public static let balanceRange: ClosedRange<Double> = -0.25...0.25

    // Tone
    /// Exposure in stops, applied in linear light.
    public var exposure: Double = 0
    /// −1...1: a uniform lift (or drop) of the displayed tones.
    public var brightness: Double = 0
    /// −1 flattens, +1 adds a strong S-curve.
    public var contrast: Double = 0
    /// −1 recovers bright tones, +1 brightens them. White stays white.
    public var highlights: Double = 0
    /// −1 deepens dark tones, +1 opens them up. Black stays black.
    public var shadows: Double = 0
    /// Midtone gamma; above 1 brightens midtones.
    public var gamma: Double = 1
    /// 0...1: lifts the black point (and slightly lowers white) for a matte look.
    public var fade: Double = 0

    // Colour
    /// −1 is monochrome, +1 doubles colourfulness.
    public var saturation: Double = 0
    /// Like saturation, but favours muted colours (protects skin).
    public var vibrance: Double = 0
    /// −1 cool (blue) … +1 warm (amber).
    public var temperature: Double = 0
    /// −1 green … +1 magenta.
    public var tint: Double = 0
    /// Colour offsets added to shadows, midtones and highlights (colour balance / split toning).
    public var shadowBalance: RGBVector = .zero
    public var midtoneBalance: RGBVector = .zero
    public var highlightBalance: RGBVector = .zero
    /// Converts to black and white using `monochromeMix` channel weights.
    public var monochrome = false
    public var monochromeMix = RGBVector(0.2126, 0.7152, 0.0722)

    // Texture (applied by the renderer)
    public var vignette: Double = 0
    public var grain: Double = 0
    public var sharpness: Double = 0
    public var glow: Double = 0

    public init() {}

    /// A grade that changes nothing.
    public static let neutral = ColorGrade()

    /// True when the per-pixel colour transform is the identity.
    public var hasColorTransform: Bool {
        var colorOnly = self
        colorOnly.vignette = 0
        colorOnly.grain = 0
        colorOnly.sharpness = 0
        colorOnly.glow = 0
        return colorOnly != .neutral
    }

    public var hasTexture: Bool {
        vignette > 0 || grain > 0 || sharpness > 0 || glow > 0
    }

    public var isNeutral: Bool { self == .neutral }

    public func clamped() -> ColorGrade {
        var g = self
        g.exposure = exposure.clamped(to: Self.exposureRange)
        g.brightness = brightness.clamped(to: Self.unitRange)
        g.contrast = contrast.clamped(to: Self.unitRange)
        g.highlights = highlights.clamped(to: Self.unitRange)
        g.shadows = shadows.clamped(to: Self.unitRange)
        g.gamma = gamma.clamped(to: Self.gammaRange)
        g.fade = fade.clamped(to: 0...1)
        g.saturation = saturation.clamped(to: Self.unitRange)
        g.vibrance = vibrance.clamped(to: Self.unitRange)
        g.temperature = temperature.clamped(to: Self.unitRange)
        g.tint = tint.clamped(to: Self.unitRange)
        g.shadowBalance = shadowBalance.clamped(to: Self.balanceRange)
        g.midtoneBalance = midtoneBalance.clamped(to: Self.balanceRange)
        g.highlightBalance = highlightBalance.clamped(to: Self.balanceRange)
        g.monochromeMix = monochromeMix.clamped(to: 0...1)
        g.vignette = vignette.clamped(to: 0...1)
        g.grain = grain.clamped(to: 0...1)
        g.sharpness = sharpness.clamped(to: 0...1)
        g.glow = glow.clamped(to: 0...1)
        return g
    }

    /// The grade with user adjustments added on top.
    public func adding(_ adjustments: LookAdjustments) -> ColorGrade {
        var g = self
        g.exposure += adjustments.exposure
        g.brightness += adjustments.brightness
        g.contrast += adjustments.contrast
        g.saturation += adjustments.saturation
        g.vibrance += adjustments.vibrance
        g.temperature += adjustments.temperature
        g.tint += adjustments.tint
        g.highlights += adjustments.highlights
        g.shadows += adjustments.shadows
        g.gamma *= pow(2, adjustments.gamma * LookAdjustments.gammaStops)
        g.shadowBalance = g.shadowBalance + adjustments.shadowWheel.offset
        g.midtoneBalance = g.midtoneBalance + adjustments.midtoneWheel.offset
        g.highlightBalance = g.highlightBalance + adjustments.highlightWheel.offset
        g.fade += adjustments.fade
        g.vignette += adjustments.vignette
        g.grain += adjustments.grain
        g.sharpness += adjustments.sharpness
        return g.clamped()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ColorGrade()
        exposure = c.decode(.exposure, default: d.exposure)
        brightness = c.decode(.brightness, default: d.brightness)
        contrast = c.decode(.contrast, default: d.contrast)
        highlights = c.decode(.highlights, default: d.highlights)
        shadows = c.decode(.shadows, default: d.shadows)
        gamma = c.decode(.gamma, default: d.gamma)
        fade = c.decode(.fade, default: d.fade)
        saturation = c.decode(.saturation, default: d.saturation)
        vibrance = c.decode(.vibrance, default: d.vibrance)
        temperature = c.decode(.temperature, default: d.temperature)
        tint = c.decode(.tint, default: d.tint)
        shadowBalance = c.decode(.shadowBalance, default: d.shadowBalance)
        midtoneBalance = c.decode(.midtoneBalance, default: d.midtoneBalance)
        highlightBalance = c.decode(.highlightBalance, default: d.highlightBalance)
        monochrome = c.decode(.monochrome, default: d.monochrome)
        monochromeMix = c.decode(.monochromeMix, default: d.monochromeMix)
        vignette = c.decode(.vignette, default: d.vignette)
        grain = c.decode(.grain, default: d.grain)
        sharpness = c.decode(.sharpness, default: d.sharpness)
        glow = c.decode(.glow, default: d.glow)
        self = clamped()
    }
}

/// Simple, user-facing adjustments layered on top of a preset (or on the
/// original image). Each is a delta added to the matching grade parameter;
/// gamma is in stops of the grade's gamma, and the colour wheels add colour
/// balance to shadows, midtones and highlights.
public struct LookAdjustments: Codable, Hashable, Sendable {
    public static let exposureRange: ClosedRange<Double> = -1...1
    public static let unitRange: ClosedRange<Double> = -1...1
    public static let textureRange: ClosedRange<Double> = -1...1
    /// How far the gamma adjustment moves the grade's gamma at ±1, in stops (×2^±0.5).
    public static let gammaStops = 0.5

    // Light
    public var exposure: Double = 0
    public var brightness: Double = 0
    public var contrast: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var gamma: Double = 0

    // Colour
    public var saturation: Double = 0
    public var vibrance: Double = 0
    public var temperature: Double = 0
    public var tint: Double = 0
    public var shadowWheel = ColorWheel.zero
    public var midtoneWheel = ColorWheel.zero
    public var highlightWheel = ColorWheel.zero

    // Finish
    public var fade: Double = 0
    public var vignette: Double = 0
    public var grain: Double = 0
    public var sharpness: Double = 0

    public init() {}

    public var isZero: Bool { self == LookAdjustments() }

    /// Only the basic light and colour adjustments (exposure, brightness,
    /// contrast, highlights, shadows, saturation, vibrance, temperature and
    /// tint), without gamma, colour balance or the finish (fade, vignette,
    /// grain, sharpness), which belong to advanced grading.
    public var basicOnly: LookAdjustments {
        var a = LookAdjustments()
        a.exposure = exposure
        a.brightness = brightness
        a.contrast = contrast
        a.highlights = highlights
        a.shadows = shadows
        a.saturation = saturation
        a.vibrance = vibrance
        a.temperature = temperature
        a.tint = tint
        return a
    }

    public func clamped() -> LookAdjustments {
        var a = self
        a.exposure = exposure.clamped(to: Self.exposureRange)
        a.brightness = brightness.clamped(to: Self.unitRange)
        a.contrast = contrast.clamped(to: Self.unitRange)
        a.highlights = highlights.clamped(to: Self.unitRange)
        a.shadows = shadows.clamped(to: Self.unitRange)
        a.gamma = gamma.clamped(to: Self.unitRange)
        a.saturation = saturation.clamped(to: Self.unitRange)
        a.vibrance = vibrance.clamped(to: Self.unitRange)
        a.temperature = temperature.clamped(to: Self.unitRange)
        a.tint = tint.clamped(to: Self.unitRange)
        a.shadowWheel = shadowWheel.clamped()
        a.midtoneWheel = midtoneWheel.clamped()
        a.highlightWheel = highlightWheel.clamped()
        a.fade = fade.clamped(to: Self.textureRange)
        a.vignette = vignette.clamped(to: Self.textureRange)
        a.grain = grain.clamped(to: Self.textureRange)
        a.sharpness = sharpness.clamped(to: Self.textureRange)
        return a
    }

    /// Both sets of adjustments applied together.
    public func combined(with other: LookAdjustments) -> LookAdjustments {
        var a = self
        a.exposure += other.exposure
        a.brightness += other.brightness
        a.contrast += other.contrast
        a.highlights += other.highlights
        a.shadows += other.shadows
        a.gamma += other.gamma
        a.saturation += other.saturation
        a.vibrance += other.vibrance
        a.temperature += other.temperature
        a.tint += other.tint
        a.shadowWheel = shadowWheel + other.shadowWheel
        a.midtoneWheel = midtoneWheel + other.midtoneWheel
        a.highlightWheel = highlightWheel + other.highlightWheel
        a.fade += other.fade
        a.vignette += other.vignette
        a.grain += other.grain
        a.sharpness += other.sharpness
        return a.clamped()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = c.decode(.exposure, default: 0)
        brightness = c.decode(.brightness, default: 0)
        contrast = c.decode(.contrast, default: 0)
        highlights = c.decode(.highlights, default: 0)
        shadows = c.decode(.shadows, default: 0)
        gamma = c.decode(.gamma, default: 0)
        saturation = c.decode(.saturation, default: 0)
        vibrance = c.decode(.vibrance, default: 0)
        temperature = c.decode(.temperature, default: 0)
        tint = c.decode(.tint, default: 0)
        shadowWheel = c.decode(.shadowWheel, default: ColorWheel.zero)
        midtoneWheel = c.decode(.midtoneWheel, default: ColorWheel.zero)
        highlightWheel = c.decode(.highlightWheel, default: ColorWheel.zero)
        fade = c.decode(.fade, default: 0)
        vignette = c.decode(.vignette, default: 0)
        grain = c.decode(.grain, default: 0)
        sharpness = c.decode(.sharpness, default: 0)
        self = clamped()
    }
}

/// A colour-wheel position for one tonal range: a point in the unit disc of
/// the Rec. 709 chroma plane (blue–yellow, red–cyan). Its colour offset
/// leaves luminance unchanged, and two positions add like vectors, so
/// adjustments combine exactly.
public struct ColorWheel: Codable, Hashable, Sendable {
    /// Blue (+) ↔ yellow (−).
    public var cb: Double
    /// Red (+) ↔ cyan (−).
    public var cr: Double

    /// Strongest channel offset at full amount: subtle enough for grading.
    static let strength = 0.08
    /// The chroma-plane angle of pure red, so hue 0° is red.
    static let redAngle = atan2(0.5, -0.1146)

    public init(cb: Double = 0, cr: Double = 0) {
        self.cb = cb
        self.cr = cr
    }

    /// A position from a hue (0° red, about 120° green, about 240° blue) and
    /// an amount from 0 to 1.
    public init(hueDegrees: Double, amount: Double) {
        let angle = hueDegrees * .pi / 180 + Self.redAngle
        let radius = amount.clamped(to: 0...1)
        self.init(cb: cos(angle) * radius, cr: sin(angle) * radius)
    }

    public static let zero = ColorWheel()

    public var amount: Double { min(1, (cb * cb + cr * cr).squareRoot()) }

    /// 0..<360; 0 when the amount is zero.
    public var hueDegrees: Double {
        guard amount > 0 else { return 0 }
        var degrees = (atan2(cr, cb) - Self.redAngle) * 180 / .pi
        degrees = degrees.truncatingRemainder(dividingBy: 360)
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The RGB offset this position adds (zero luminance).
    public var offset: RGBVector {
        let k = Self.strength
        return RGBVector(1.5748 * cr * k, (-0.1873 * cb - 0.4681 * cr) * k, 1.8556 * cb * k)
    }

    /// Kept inside the unit disc.
    public func clamped() -> ColorWheel {
        let length = (cb * cb + cr * cr).squareRoot()
        guard length > 1 else { return self }
        return ColorWheel(cb: cb / length, cr: cr / length)
    }

    public static func + (lhs: ColorWheel, rhs: ColorWheel) -> ColorWheel {
        ColorWheel(cb: lhs.cb + rhs.cb, cr: lhs.cr + rhs.cr).clamped()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cb = c.decode(.cb, default: 0)
        cr = c.decode(.cr, default: 0)
        self = clamped()
    }
}
