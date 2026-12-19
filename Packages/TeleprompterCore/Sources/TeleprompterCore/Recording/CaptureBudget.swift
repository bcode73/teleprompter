import Foundation

/// Limits for grading every frame live while recording.
///
/// Colour grading runs on the GPU for every captured frame, for both the
/// preview and the file. 4K at 60 fps would need twice the work of 4K at
/// 30 fps on top of HEVC encoding, which risks dropped frames and heat, so
/// graded 4K is recorded at up to 30 fps. Ungraded recording is unaffected.
public enum CaptureBudget {

    public static func maximumGradedFrameRate(for resolution: VideoResolution) -> FrameRateOption {
        resolution == .uhd4K ? .fps30 : .fps60
    }

    /// The frame rate to record at, given whether a look is applied live.
    public static func frameRate(
        requested: FrameRateOption,
        resolution: VideoResolution,
        isGrading: Bool
    ) -> FrameRateOption {
        guard isGrading else { return requested }
        let limit = maximumGradedFrameRate(for: resolution)
        return requested.rawValue > limit.rawValue ? limit : requested
    }
}
