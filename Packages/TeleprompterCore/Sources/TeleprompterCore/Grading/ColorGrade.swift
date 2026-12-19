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
public struct ColorGrade: Codable, Equatable, Sendable {
    public static let exposureRange: ClosedRange<Double> = -2...2
    public static let unitRange: ClosedRange<Double> = -1...1
    public static let gammaRange: ClosedRange<Double> = 0.5...2
    public static let balanceRange: ClosedRange<Double> = -0.25...0.25

    // Tone
    /// Exposure in stops, applied in linear light.
    public var exposure: Double = 0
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
        g.contrast += adjustments.contrast
        g.saturation += adjustments.saturation
        g.temperature += adjustments.temperature
        g.tint += adjustments.tint
        g.highlights += adjustments.highlights
        g.shadows += adjustments.shadows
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
/// original image). Each is a delta added to the matching grade parameter.
public struct LookAdjustments: Codable, Equatable, Sendable {
    public static let exposureRange: ClosedRange<Double> = -1...1
    public static let unitRange: ClosedRange<Double> = -1...1
    public static let textureRange: ClosedRange<Double> = -1...1

    public var exposure: Double = 0
    public var contrast: Double = 0
    public var saturation: Double = 0
    public var temperature: Double = 0
    public var tint: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var fade: Double = 0
    public var vignette: Double = 0
    public var grain: Double = 0
    public var sharpness: Double = 0

    public init() {}

    public var isZero: Bool { self == LookAdjustments() }

    public func clamped() -> LookAdjustments {
        var a = self
        a.exposure = exposure.clamped(to: Self.exposureRange)
        a.contrast = contrast.clamped(to: Self.unitRange)
        a.saturation = saturation.clamped(to: Self.unitRange)
        a.temperature = temperature.clamped(to: Self.unitRange)
        a.tint = tint.clamped(to: Self.unitRange)
        a.highlights = highlights.clamped(to: Self.unitRange)
        a.shadows = shadows.clamped(to: Self.unitRange)
        a.fade = fade.clamped(to: Self.textureRange)
        a.vignette = vignette.clamped(to: Self.textureRange)
        a.grain = grain.clamped(to: Self.textureRange)
        a.sharpness = sharpness.clamped(to: Self.textureRange)
        return a
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = c.decode(.exposure, default: 0)
        contrast = c.decode(.contrast, default: 0)
        saturation = c.decode(.saturation, default: 0)
        temperature = c.decode(.temperature, default: 0)
        tint = c.decode(.tint, default: 0)
        highlights = c.decode(.highlights, default: 0)
        shadows = c.decode(.shadows, default: 0)
        fade = c.decode(.fade, default: 0)
        vignette = c.decode(.vignette, default: 0)
        grain = c.decode(.grain, default: 0)
        sharpness = c.decode(.sharpness, default: 0)
        self = clamped()
    }
}
