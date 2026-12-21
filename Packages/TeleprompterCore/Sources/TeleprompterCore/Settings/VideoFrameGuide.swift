import Foundation

/// A shape drawn over the video preview to help frame a shot for where it
/// will be posted. On screen only: the recording keeps the camera's full frame.
public enum VideoFrameGuide: String, Codable, CaseIterable, Sendable {
    case off
    /// 2.39:1, the cinema widescreen shape.
    case widescreen
    /// 9:16, for Reels, TikTok and Shorts.
    case vertical
    /// 4:5, for feed posts.
    case feed
    /// 1:1.
    case square

    public var title: String {
        switch self {
        case .off: return "Off"
        case .widescreen: return "2.39:1 Widescreen"
        case .vertical: return "9:16 Vertical"
        case .feed: return "4:5 Feed"
        case .square: return "1:1 Square"
        }
    }

    /// Width divided by height of the shape; nil when off.
    public var aspectRatio: Double? {
        switch self {
        case .off: return nil
        case .widescreen: return 2.39
        case .vertical: return 9.0 / 16.0
        case .feed: return 4.0 / 5.0
        case .square: return 1
        }
    }

    /// The largest rectangle of this shape centred in a frame of the given
    /// size, or nil when the guide is off or the frame already has (almost)
    /// that shape, so there's nothing to mark.
    public func rect(inWidth width: Double, height: Double) -> GuideRect? {
        guard let ratio = aspectRatio, width > 0, height > 0 else { return nil }
        let frameRatio = width / height
        guard abs(frameRatio - ratio) / ratio > 0.01 else { return nil }
        let size: (width: Double, height: Double) = frameRatio > ratio
            ? (height * ratio, height)
            : (width, width / ratio)
        return GuideRect(
            x: (width - size.width) / 2,
            y: (height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// A rectangle in the frame's coordinates.
public struct GuideRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}
