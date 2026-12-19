import Foundation

/// Pure scrolling maths shared by the teleprompter renderer.
public enum ScrollPhysics {

    /// Scroll velocity, in points per second, that makes the reading line move
    /// through the text at `wordsPerMinute`.
    ///
    /// Speed is expressed in words per minute (rather than an abstract 1–10
    /// scale) so the same number drives the duration estimate in the editor
    /// and the actual scroll rate, whatever font size or margins are in use.
    public static func velocity(wordsPerMinute: Double, contentHeight: Double, wordCount: Int) -> Double {
        guard wordsPerMinute > 0, contentHeight > 0, wordCount > 0 else { return 0 }
        let pointsPerWord = contentHeight / Double(wordCount)
        return wordsPerMinute / 60 * pointsPerWord
    }

    /// Moves `current` towards `target` with exponential smoothing, limited to
    /// `maximumSpeed` points per second. Used to glide the text to the line
    /// the speaker has reached in voice-follow mode instead of jumping.
    ///
    /// - Parameters:
    ///   - timeConstant: Seconds to cover ~63% of the remaining distance.
    public static func approach(
        current: Double,
        target: Double,
        deltaTime: Double,
        timeConstant: Double = 0.35,
        maximumSpeed: Double = 1_800
    ) -> Double {
        guard deltaTime > 0 else { return current }
        let remaining = target - current
        if abs(remaining) < 0.25 { return target }
        let fraction = 1 - exp(-deltaTime / max(timeConstant, 0.001))
        var step = remaining * fraction
        let maximumStep = maximumSpeed * deltaTime
        step = min(max(step, -maximumStep), maximumStep)
        return current + step
    }

    /// Clamps a content offset to the scrollable range.
    public static func clamp(_ offset: Double, minimum: Double, maximum: Double) -> Double {
        guard maximum >= minimum else { return minimum }
        return min(max(offset, minimum), maximum)
    }
}
