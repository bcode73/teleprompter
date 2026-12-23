import XCTest
@testable import TeleprompterCore

final class RecordingSequencerTests: XCTestCase {
    private typealias Sequencer = RecordingSequencer<Double, String>

    /// Short names for the actions, so expectations read like a timeline.
    private func names(_ actions: [Sequencer.Action]) -> [String] {
        actions.map { action in
            switch action {
            case .pause: return "pause"
            case .resume: return "resume"
            case .audio(let name): return name
            case .video: return "video"
            case .finish: return "finish"
            }
        }
    }

    func testDelayedVideoFromBeforeTheStartIsDropped() {
        // Stabilized frames arrive ~1.5 s late: the first frames handed over
        // after the start tap at t=10 were captured before it.
        var sequencer = Sequencer(startTime: 10)
        XCTAssertEqual(names(sequencer.video(at: 8.5)), [])
        XCTAssertEqual(names(sequencer.video(at: 9.9)), [])
        XCTAssertEqual(names(sequencer.video(at: 10)), ["video"])
    }

    func testAudioWaitsForVideoAndKeepsItsOrder() {
        var sequencer = Sequencer(startTime: 10)
        sequencer.addAudio("a9", at: 9)  // before the start: dropped
        sequencer.addAudio("a10", at: 10)
        sequencer.addAudio("a10.5", at: 10.5)
        sequencer.addAudio("a11", at: 11)
        XCTAssertEqual(sequencer.pendingAudioCount, 3)
        XCTAssertEqual(names(sequencer.video(at: 10.5)), ["a10", "video"])
        XCTAssertEqual(names(sequencer.video(at: 11.2)), ["a10.5", "a11", "video"])
        XCTAssertEqual(sequencer.pendingAudioCount, 0)
    }

    func testStopFinishesWhenVideoCatchesUp() {
        var sequencer = Sequencer(startTime: 10)
        _ = sequencer.video(at: 10)
        sequencer.addAudio("a19", at: 19)
        sequencer.stop(at: 20)
        sequencer.addAudio("a20.5", at: 20.5)  // after the stop: dropped
        // Video still has 1.5 s to deliver: it keeps being written.
        XCTAssertEqual(names(sequencer.video(at: 18.5)), ["video"])
        XCTAssertEqual(names(sequencer.video(at: 19.9)), ["a19", "video"])
        XCTAssertFalse(sequencer.isFinished)
        XCTAssertEqual(names(sequencer.video(at: 20)), ["finish"])
        XCTAssertTrue(sequencer.isFinished)
        XCTAssertEqual(names(sequencer.video(at: 20.1)), [])
    }

    func testPauseAndResumeHappenAtTheirTimesInTheStream() {
        var sequencer = Sequencer(startTime: 0)
        sequencer.pause(at: 5)
        sequencer.resume(at: 8)
        sequencer.addAudio("a4", at: 4)
        sequencer.addAudio("a6", at: 6)
        sequencer.addAudio("a9", at: 9)
        XCTAssertEqual(names(sequencer.video(at: 4.5)), ["a4", "video"])
        XCTAssertEqual(names(sequencer.video(at: 5)), ["pause", "video"])
        XCTAssertEqual(names(sequencer.video(at: 8.5)), ["a6", "resume", "video"])
        XCTAssertEqual(names(sequencer.video(at: 9.5)), ["a9", "video"])
    }

    func testFinishNowReleasesWhatIsLeftWhenFramesStop() {
        var sequencer = Sequencer(startTime: 0)
        _ = sequencer.video(at: 1)
        sequencer.addAudio("a2", at: 2)
        sequencer.addAudio("a3", at: 3)
        sequencer.stop(at: 3.5)
        XCTAssertEqual(names(sequencer.finishNow()), ["a2", "a3", "finish"])
        XCTAssertTrue(sequencer.isFinished)
        XCTAssertEqual(names(sequencer.finishNow()), [])
    }

    func testFinishNowWithoutAStop() {
        var sequencer = Sequencer(startTime: 0)
        sequencer.addAudio("a1", at: 1)
        sequencer.pause(at: 2)
        XCTAssertEqual(names(sequencer.finishNow()), ["a1", "pause", "finish"])
    }

    func testWithoutDelayNothingIsHeldBack() {
        // Stabilization off: video and audio arrive together.
        var sequencer = Sequencer(startTime: 0)
        var written: [String] = []
        for step in 0..<5 {
            let time = Double(step) / 10
            sequencer.addAudio("a\(step)", at: time)
            written += names(sequencer.video(at: time + 0.01))
        }
        XCTAssertEqual(written, ["a0", "video", "a1", "video", "a2", "video", "a3", "video", "a4", "video"])
    }
}
