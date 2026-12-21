import Foundation

/// A media timestamp the timeline can do arithmetic on.
///
/// The app conforms `CMTime`; tests use `Double` seconds. Named methods are
/// used instead of operators to avoid clashing with operators the conforming
/// types already define.
public protocol TimelineTime: Equatable {
    static var timelineZero: Self { get }
    func timelineAdding(_ other: Self) -> Self
    func timelineSubtracting(_ other: Self) -> Self
    func timelineIsBefore(_ other: Self) -> Bool
}

extension Double: TimelineTime {
    public static var timelineZero: Double { 0 }
    public func timelineAdding(_ other: Double) -> Double { self + other }
    public func timelineSubtracting(_ other: Double) -> Double { self - other }
    public func timelineIsBefore(_ other: Double) -> Bool { self < other }
}

/// Decides which captured samples are written to a movie file, and with what
/// timestamps, so recording can be paused and resumed into a single,
/// continuous file.
///
/// While paused, samples are dropped. On resume, the gap is removed by
/// shifting all later timestamps back by the paused duration, so the output
/// has no frozen frames or silence where the pause was. Video defines the
/// timeline: the session starts on the first video frame, and the offset is
/// recomputed on the first video frame after a resume. Audio is dropped until
/// that frame arrives and whenever it would overlap previously written audio,
/// which keeps both tracks monotonic as `AVAssetWriter` requires.
public struct PausableTimeline<Time: TimelineTime> {

    public enum Decision: Equatable {
        case drop
        /// Write the sample at `time`. `startsSession` is true for the very
        /// first sample, at which the writer session must be started.
        case write(time: Time, startsSession: Bool)
    }

    public private(set) var isPaused = false
    public private(set) var hasStarted = false

    private var offset = Time.timelineZero
    private var awaitingResumeFrame = false
    private var sessionStart: Time?
    private var lastVideoTime: Time?
    private var lastVideoEnd: Time?
    private var lastAudioEnd: Time?

    public init() {}

    public mutating func pause() {
        guard !isPaused else { return }
        isPaused = true
    }

    public mutating func resume() {
        guard isPaused else { return }
        isPaused = false
        if hasStarted { awaitingResumeFrame = true }
    }

    /// Duration written so far, measured on the output timeline.
    public var writtenDuration: Time {
        guard let start = sessionStart, let end = lastVideoEnd else { return .timelineZero }
        return end.timelineSubtracting(start)
    }

    /// - Parameters:
    ///   - time: The frame's presentation timestamp on the capture clock.
    ///   - frameDuration: Nominal duration of one frame (1 / frame rate).
    public mutating func processVideo(at time: Time, frameDuration: Time) -> Decision {
        if isPaused { return .drop }

        guard hasStarted, let lastEnd = lastVideoEnd else {
            hasStarted = true
            sessionStart = time
            lastVideoTime = time
            lastVideoEnd = time.timelineAdding(frameDuration)
            return .write(time: time, startsSession: true)
        }

        if awaitingResumeFrame {
            // Place this frame right after the last frame before the pause.
            offset = time.timelineSubtracting(lastEnd)
            awaitingResumeFrame = false
        }

        let adjusted = time.timelineSubtracting(offset)
        if let last = lastVideoTime, !last.timelineIsBefore(adjusted) {
            return .drop
        }
        lastVideoTime = adjusted
        lastVideoEnd = adjusted.timelineAdding(frameDuration)
        return .write(time: adjusted, startsSession: false)
    }

    public mutating func processAudio(at time: Time, duration: Time) -> Decision {
        guard hasStarted, !isPaused, !awaitingResumeFrame, let start = sessionStart else { return .drop }
        let adjusted = time.timelineSubtracting(offset)
        if adjusted.timelineIsBefore(start) { return .drop }
        if let lastEnd = lastAudioEnd, adjusted.timelineIsBefore(lastEnd) { return .drop }
        lastAudioEnd = adjusted.timelineAdding(duration)
        return .write(time: adjusted, startsSession: false)
    }
}
