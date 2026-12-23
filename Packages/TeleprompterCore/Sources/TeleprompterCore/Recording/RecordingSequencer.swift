import Foundation

/// Puts a recording's audio and the user's start, pause, resume and stop
/// taps in the order they happened, measured against the video frames'
/// timestamps.
///
/// Stabilized video reaches the app a second or more after it was captured,
/// while audio and taps arrive right away. Writing each as it arrives would
/// record video from before the start tap, cut the last second before the
/// stop tap and put pauses in the wrong place. Instead, audio and taps wait
/// here until a video frame with a later timestamp arrives, and are then
/// released in timestamp order, followed by that frame. Everything uses the
/// capture session's clock.
public struct RecordingSequencer<Time: TimelineTime, Audio> {

    public enum Action {
        case pause
        case resume
        case audio(Audio)
        /// Write the video frame that was just passed in.
        case video
        /// The stop time has been reached: finish the file. Nothing follows.
        case finish
    }

    private enum EventKind {
        case pause
        case resume
        case stop
    }

    private struct Event {
        let time: Time
        let kind: EventKind
    }

    public let startTime: Time
    public private(set) var isFinished = false
    public private(set) var stopTime: Time?

    private var events: [Event] = []
    private var audio: [(time: Time, sample: Audio)] = []

    public init(startTime: Time) {
        self.startTime = startTime
    }

    /// Audio samples waiting for video to catch up.
    public var pendingAudioCount: Int { audio.count }

    public mutating func pause(at time: Time) {
        addEvent(Event(time: time, kind: .pause))
    }

    public mutating func resume(at time: Time) {
        addEvent(Event(time: time, kind: .resume))
    }

    /// Asks to stop at `time`. Later samples are dropped; the file is
    /// finished once a video frame from `time` or later arrives (or when
    /// `finishNow()` is called because no more frames are coming).
    public mutating func stop(at time: Time) {
        guard stopTime == nil else { return }
        stopTime = time
        addEvent(Event(time: time, kind: .stop))
    }

    /// Holds an audio sample until the video reaches its time. Samples from
    /// before the start or after the stop are dropped.
    public mutating func addAudio(_ sample: Audio, at time: Time) {
        guard !isFinished, !time.timelineIsBefore(startTime) else { return }
        if let stopTime, !time.timelineIsBefore(stopTime) { return }
        audio.append((time, sample))
    }

    /// A video frame arrived: everything before it, then the frame itself
    /// (unless it's from before the start or the stop has been reached).
    public mutating func video(at time: Time) -> [Action] {
        guard !isFinished else { return [] }
        var actions = release(through: time)
        if !isFinished, !time.timelineIsBefore(startTime) {
            actions.append(.video)
        }
        return actions
    }

    /// No more video is coming (the camera stopped, or frames stopped
    /// arriving): releases everything held, in order, and finishes.
    public mutating func finishNow() -> [Action] {
        guard !isFinished else { return [] }
        var actions = release(through: nil)
        if !isFinished {
            actions.append(.finish)
            isFinished = true
        }
        return actions
    }

    // MARK: - Private

    private mutating func addEvent(_ event: Event) {
        guard !isFinished else { return }
        // Keep events in time order (taps arrive in order, but be safe).
        let index = events.firstIndex { event.time.timelineIsBefore($0.time) } ?? events.endIndex
        events.insert(event, at: index)
    }

    /// Releases held audio from before `bound` and events at or before it
    /// (everything when `bound` is nil), in timestamp order. Audio from the
    /// same moment as an event goes first.
    private mutating func release(through bound: Time?) -> [Action] {
        var actions: [Action] = []
        while !isFinished {
            let audioDue = audio.first.map { sample in bound.map { sample.time.timelineIsBefore($0) } ?? true } ?? false
            let eventDue = events.first.map { event in bound.map { !$0.timelineIsBefore(event.time) } ?? true } ?? false
            guard audioDue || eventDue else { break }

            let takeAudio = audioDue && (!eventDue || !events[0].time.timelineIsBefore(audio[0].time))
            if takeAudio {
                actions.append(.audio(audio.removeFirst().sample))
                continue
            }
            switch events.removeFirst().kind {
            case .pause:
                actions.append(.pause)
            case .resume:
                actions.append(.resume)
            case .stop:
                actions.append(.finish)
                isFinished = true
                events.removeAll()
                audio.removeAll()
            }
        }
        return actions
    }
}
