import Foundation

/// The per-pixel colour transform of a `ColorGrade`.
///
/// Inputs and outputs are gamma-encoded (Rec. 709 / sRGB) values in 0...1.
/// The same function generates the 3D LUT used on the GPU, so what the
/// tests check here is exactly what the camera, the editor and exports apply.
public enum GradeMath {

    // Rec. 709 luma weights.
    static let lumaWeights = RGBVector(0.2126, 0.7152, 0.0722)
    /// How far brightness ±1 moves every tone.
    static let brightnessScale = 0.2

    public static func luma(_ c: RGBVector) -> Double {
        c.r * lumaWeights.r + c.g * lumaWeights.g + c.b * lumaWeights.b
    }

    /// Applies the colour part of `grade` (everything except texture).
    public static func apply(_ grade: ColorGrade, to input: RGBVector) -> RGBVector {
        var c = input.clamped(to: 0...1)

        // 1. Exposure and white balance, in linear light.
        let balance = whiteBalanceGains(temperature: grade.temperature, tint: grade.tint)
        let exposureGain = pow(2, grade.exposure)
        c = RGBVector(
            toGamma(toLinear(c.r) * exposureGain * balance.r),
            toGamma(toLinear(c.g) * exposureGain * balance.g),
            toGamma(toLinear(c.b) * exposureGain * balance.b)
        ).clamped(to: 0...1)

        // 2. Contrast: an S-curve per channel, like film.
        if grade.contrast != 0 {
            c = RGBVector(
                contrastCurve(c.r, grade.contrast),
                contrastCurve(c.g, grade.contrast),
                contrastCurve(c.b, grade.contrast)
            )
        }

        // 3. Highlights and shadows on luminance, preserving hue.
        if grade.highlights != 0 || grade.shadows != 0 {
            let y = luma(c)
            let target = toneCurve(y, highlights: grade.highlights, shadows: grade.shadows)
            if y > 0.0001 {
                c = (c * (target / y)).clamped(to: 0...1)
            } else {
                c = RGBVector(target, target, target)
            }
        }

        // 4. Midtone gamma.
        if grade.gamma != 1 {
            let power = 1 / grade.gamma
            c = RGBVector(pow(c.r, power), pow(c.g, power), pow(c.b, power))
        }

        // 4b. Brightness: a uniform lift or drop of the displayed tones.
        if grade.brightness != 0 {
            let offset = brightnessScale * grade.brightness
            c = RGBVector(c.r + offset, c.g + offset, c.b + offset).clamped(to: 0...1)
        }

        // 5. Saturation, vibrance or black and white.
        if grade.monochrome {
            let mix = grade.monochromeMix
            let total = max(mix.r + mix.g + mix.b, 0.0001)
            let value = (c.r * mix.r + c.g * mix.g + c.b * mix.b) / total
            c = RGBVector(value, value, value)
        } else if grade.saturation != 0 || grade.vibrance != 0 {
            let y = luma(c)
            let chroma = max(c.r, c.g, c.b) - min(c.r, c.g, c.b)
            let vibranceFactor = 1 + grade.vibrance * (1 - chroma)
            let factor = max(0, (1 + grade.saturation) * vibranceFactor)
            c = RGBVector(
                y + (c.r - y) * factor,
                y + (c.g - y) * factor,
                y + (c.b - y) * factor
            ).clamped(to: 0...1)
        }

        // 6. Colour balance: tint shadows, midtones and highlights separately.
        let y = luma(c)
        let shadowWeight = (1 - y) * (1 - y)
        let highlightWeight = y * y
        let midtoneWeight = max(0, 1 - shadowWeight - highlightWeight)
        c = c + grade.shadowBalance * shadowWeight
            + grade.midtoneBalance * midtoneWeight
            + grade.highlightBalance * highlightWeight

        // 7. Fade: lift blacks, soften whites.
        if grade.fade > 0 {
            let black = 0.14 * grade.fade
            let white = 1 - 0.05 * grade.fade
            c = RGBVector(
                black + c.r * (white - black),
                black + c.g * (white - black),
                black + c.b * (white - black)
            )
        }

        return c.clamped(to: 0...1)
    }

    /// The colour part of `grade` blended with the original by `intensity`
    /// (0 = original, 1 = full grade). This is what the intensity slider does.
    public static func apply(_ grade: ColorGrade, to input: RGBVector, intensity: Double) -> RGBVector {
        let t = intensity.clamped(to: 0...1)
        let original = input.clamped(to: 0...1)
        guard t > 0 else { return original }
        let graded = apply(grade, to: original)
        return original * (1 - t) + graded * t
    }

    // MARK: - Curves

    static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func toGamma(_ c: Double) -> Double {
        let v = max(0, c)
        return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    /// Channel gains for a temperature/tint shift, normalised so neutral
    /// greys keep their brightness.
    static func whiteBalanceGains(temperature: Double, tint: Double) -> RGBVector {
        guard temperature != 0 || tint != 0 else { return RGBVector(1, 1, 1) }
        let r = (1 + 0.14 * temperature) * (1 + 0.05 * tint)
        let g = (1 + 0.02 * temperature) * (1 - 0.12 * tint)
        let b = (1 - 0.22 * temperature) * (1 + 0.05 * tint)
        let y = r * lumaWeights.r + g * lumaWeights.g + b * lumaWeights.b
        return RGBVector(r / y, g / y, b / y)
    }

    /// −1 flattens around mid-grey; +1 blends to a smoothstep S-curve.
    static func contrastCurve(_ x: Double, _ amount: Double) -> Double {
        if amount >= 0 {
            let s = x * x * (3 - 2 * x)
            return x + amount * (s - x)
        }
        return 0.5 + (x - 0.5) * (1 + 0.6 * amount)
    }

    /// Bumps that move shadows (peak at 1/3) and highlights (peak at 2/3)
    /// while keeping black and white fixed and the curve monotonic.
    static func toneCurve(_ y: Double, highlights: Double, shadows: Double) -> Double {
        let shadowBump = 6.75 * y * (1 - y) * (1 - y)
        let highlightBump = 6.75 * y * y * (1 - y)
        return (y + 0.18 * shadows * shadowBump + 0.18 * highlights * highlightBump).clamped(to: 0...1)
    }
}

/// A 3D colour lookup table for Core Image's `CIColorCubeWithColorSpace`.
public enum ColorCube {
    public static let defaultDimension = 33

    /// RGBA float data, red changing fastest, then green, then blue. An
    /// imported LUT, if any, is applied first and the grade on its output.
    public static func data(for grade: ColorGrade, lut: CubeLUT? = nil, dimension: Int = defaultDimension) -> [Float] {
        let size = max(2, dimension)
        var values = [Float](repeating: 1, count: size * size * size * 4)
        let scale = 1 / Double(size - 1)
        var index = 0
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    var input = RGBVector(Double(red) * scale, Double(green) * scale, Double(blue) * scale)
                    if let lut { input = lut.sample(input) }
                    let output = GradeMath.apply(grade, to: input)
                    values[index] = Float(output.r)
                    values[index + 1] = Float(output.g)
                    values[index + 2] = Float(output.b)
                    values[index + 3] = 1
                    index += 4
                }
            }
        }
        return values
    }

    /// Looks up a colour with trilinear interpolation (what the GPU does).
    public static func sample(_ data: [Float], dimension: Int, at input: RGBVector) -> RGBVector {
        let size = dimension
        let maxIndex = Double(size - 1)
        let c = input.clamped(to: 0...1)
        let x = c.r * maxIndex, y = c.g * maxIndex, z = c.b * maxIndex
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down)), z0 = Int(z.rounded(.down))
        let x1 = min(x0 + 1, size - 1), y1 = min(y0 + 1, size - 1), z1 = min(z0 + 1, size - 1)
        let fx = x - Double(x0), fy = y - Double(y0), fz = z - Double(z0)

        func value(_ xi: Int, _ yi: Int, _ zi: Int) -> RGBVector {
            let i = ((zi * size + yi) * size + xi) * 4
            return RGBVector(Double(data[i]), Double(data[i + 1]), Double(data[i + 2]))
        }
        func lerp(_ a: RGBVector, _ b: RGBVector, _ t: Double) -> RGBVector { a * (1 - t) + b * t }

        let c00 = lerp(value(x0, y0, z0), value(x1, y0, z0), fx)
        let c10 = lerp(value(x0, y1, z0), value(x1, y1, z0), fx)
        let c01 = lerp(value(x0, y0, z1), value(x1, y0, z1), fx)
        let c11 = lerp(value(x0, y1, z1), value(x1, y1, z1), fx)
        return lerp(lerp(c00, c10, fy), lerp(c01, c11, fy), fz)
    }
}
