import Foundation

/// The part of a video kept by the editor, in seconds.
public struct TrimRange: Equatable, Sendable {
    /// The shortest video the editor will produce.
    public static let minimumDuration: TimeInterval = 0.5

    public private(set) var start: TimeInterval
    public private(set) var end: TimeInterval
    public let assetDuration: TimeInterval

    /// The whole video.
    public init(assetDuration: TimeInterval) {
        let total = max(0, assetDuration.isFinite ? assetDuration : 0)
        self.assetDuration = total
        self.start = 0
        self.end = total
    }

    public init(start: TimeInterval, end: TimeInterval, assetDuration: TimeInterval) {
        self.init(assetDuration: assetDuration)
        setEnd(end)
        setStart(start)
    }

    public var duration: TimeInterval { end - start }

    public var isFullLength: Bool {
        start <= 0.001 && end >= assetDuration - 0.001
    }

    /// Smallest gap kept between the handles (shorter for very short videos).
    var minimumGap: TimeInterval { min(Self.minimumDuration, assetDuration) }

    /// Moves the start, keeping at least the minimum duration before the end.
    public mutating func setStart(_ value: TimeInterval) {
        let upper = max(0, end - minimumGap)
        start = min(max(0, value.isFinite ? value : 0), upper)
    }

    /// Moves the end, keeping at least the minimum duration after the start.
    public mutating func setEnd(_ value: TimeInterval) {
        let lower = min(assetDuration, start + minimumGap)
        end = max(min(assetDuration, value.isFinite ? value : assetDuration), lower)
    }

    public mutating func reset() {
        start = 0
        end = assetDuration
    }

    /// Clamps a playback time into the kept range.
    public func clamp(_ time: TimeInterval) -> TimeInterval {
        min(max(time, start), end)
    }
}
