import Foundation

/// Decisions for exporting an edited video, kept free of AVFoundation so
/// they can be tested.
public enum ExportPlanning {

    /// How the video is produced.
    public enum Method: Equatable, Sendable {
        /// Only trimmed: frames are copied without re-encoding (fast, no
        /// quality loss).
        case passthrough
        /// Every frame is decoded, graded and re-encoded.
        case render
    }

    public static func method(hasLook: Bool) -> Method {
        hasLook ? .render : .passthrough
    }

    /// Keep re-encoded video at least as good as the source: the source's
    /// own bit rate when known, never below a quality floor for the frame
    /// size, and never absurdly high.
    public static func videoBitRate(
        sourceBitRate: Double?,
        width: Int,
        height: Int,
        frameRate: Double,
        codec: VideoCodecOption
    ) -> Int {
        let pixels = Double(max(width, 1) * max(height, 1))
        let fps = frameRate.isFinite && frameRate > 0 ? min(frameRate, 120) : 30
        let bitsPerPixel = codec == .hevc ? 0.07 : 0.11
        let floor = pixels * fps * bitsPerPixel
        let source = (sourceBitRate ?? 0).isFinite ? (sourceBitRate ?? 0) : 0
        let rate = max(source, floor)
        return Int(min(max(rate, 1_000_000), 150_000_000).rounded())
    }

    /// Rough size of the exported file, from the source's size and the
    /// share of it that is kept (with headroom for re-encoding).
    public static func estimatedBytes(
        sourceFileSize: Int64,
        sourceDuration: TimeInterval,
        keptDuration: TimeInterval,
        method: Method
    ) -> Int64 {
        guard sourceDuration > 0, sourceFileSize > 0 else { return 0 }
        let share = min(max(keptDuration / sourceDuration, 0), 1)
        let headroom = method == .render ? 1.3 : 1.05
        return Int64((Double(sourceFileSize) * share * headroom).rounded(.up))
    }

    /// Space to leave free for the system after exporting.
    public static let reserveBytes: Int64 = 200 * 1024 * 1024

    /// False when the device clearly lacks space. Unknown free space is
    /// allowed (the writer reports a real failure).
    public static func hasRoom(availableBytes: Int64?, estimatedBytes: Int64) -> Bool {
        guard let availableBytes else { return true }
        return availableBytes >= estimatedBytes + reserveBytes
    }

    /// Progress from 0 to 1 for a frame at `time` in a range.
    public static func progress(at time: TimeInterval, start: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0, time.isFinite else { return 0 }
        return min(max((time - start) / duration, 0), 1)
    }

    /// Script title for an edited copy: "Intro (Edited)".
    public static func editedTitle(_ title: String?) -> String {
        let base = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if base.isEmpty { return "Edited Recording" }
        if base.hasSuffix("(Edited)") { return base }
        return "\(base) (Edited)"
    }
}
