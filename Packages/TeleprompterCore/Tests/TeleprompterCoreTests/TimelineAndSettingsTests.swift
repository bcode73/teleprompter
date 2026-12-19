import XCTest
@testable import TeleprompterCore

final class PausableTimelineTests: XCTestCase {
    typealias Timeline = PausableTimeline<Double>
    let frame = 1.0 / 30

    func testFirstVideoFrameStartsSessionAndEarlyAudioIsDropped() {
        var timeline = Timeline()
        XCTAssertEqual(timeline.processAudio(at: 99.9, duration: 0.02), .drop)
        XCTAssertEqual(timeline.processVideo(at: 100, frameDuration: frame), .write(time: 100, startsSession: true))
        XCTAssertEqual(timeline.processAudio(at: 99.99, duration: 0.02), .drop, "audio before the session start")
        XCTAssertEqual(timeline.processAudio(at: 100.01, duration: 0.02), .write(time: 100.01, startsSession: false))
    }

    func testPauseRemovesGapFromTimeline() {
        var timeline = Timeline()
        var t = 10.0
        _ = timeline.processVideo(at: t, frameDuration: frame)
        for _ in 0..<29 {
            t += frame
            _ = timeline.processVideo(at: t, frameDuration: frame)
        }
        let lastBeforePause = t
        timeline.pause()
        XCTAssertEqual(timeline.processVideo(at: t + frame, frameDuration: frame), .drop)
        XCTAssertEqual(timeline.processAudio(at: t + frame, duration: 0.02), .drop)

        // Five seconds later, resume.
        timeline.resume()
        XCTAssertEqual(timeline.processAudio(at: t + 5, duration: 0.02), .drop, "audio waits for the resume frame")
        let resumed = timeline.processVideo(at: t + 5.01, frameDuration: frame)
        guard case let .write(time, startsSession) = resumed else { return XCTFail("expected write") }
        XCTAssertFalse(startsSession)
        XCTAssertEqual(time, lastBeforePause + frame, accuracy: 1e-9)

        // Audio captured after the resume frame lines up with the shifted video.
        guard case let .write(audioTime, _) = timeline.processAudio(at: t + 5.02, duration: 0.02) else {
            return XCTFail("expected audio write")
        }
        XCTAssertEqual(audioTime, lastBeforePause + frame + 0.01, accuracy: 1e-9)
        XCTAssertEqual(timeline.writtenDuration, 31 * frame, accuracy: 1e-9)
    }

    func testOverlappingAudioIsDropped() {
        var timeline = Timeline()
        _ = timeline.processVideo(at: 0, frameDuration: frame)
        XCTAssertEqual(timeline.processAudio(at: 0.0, duration: 0.1), .write(time: 0, startsSession: false))
        XCTAssertEqual(timeline.processAudio(at: 0.05, duration: 0.1), .drop)
        XCTAssertEqual(timeline.processAudio(at: 0.1, duration: 0.1), .write(time: 0.1, startsSession: false))
    }

    func testNonMonotonicVideoIsDropped() {
        var timeline = Timeline()
        _ = timeline.processVideo(at: 1, frameDuration: frame)
        _ = timeline.processVideo(at: 1 + frame, frameDuration: frame)
        XCTAssertEqual(timeline.processVideo(at: 1, frameDuration: frame), .drop)
    }

    func testPausingBeforeFirstFrameDelaysStart() {
        var timeline = Timeline()
        timeline.pause()
        XCTAssertEqual(timeline.processVideo(at: 1, frameDuration: frame), .drop)
        timeline.resume()
        XCTAssertEqual(timeline.processVideo(at: 2, frameDuration: frame), .write(time: 2, startsSession: true))
    }
}

final class ScrollPhysicsTests: XCTestCase {
    func testVelocityMatchesWordsPerMinute() {
        // 600 words over 6000 points = 10 points per word; 120 wpm = 2 words/s.
        XCTAssertEqual(ScrollPhysics.velocity(wordsPerMinute: 120, contentHeight: 6000, wordCount: 600), 20, accuracy: 1e-9)
        XCTAssertEqual(ScrollPhysics.velocity(wordsPerMinute: 120, contentHeight: 6000, wordCount: 0), 0)
    }

    func testApproachConvergesWithoutOvershoot() {
        var value = 0.0
        for _ in 0..<240 {
            value = ScrollPhysics.approach(current: value, target: 500, deltaTime: 1.0 / 60)
            XCTAssertLessThanOrEqual(value, 500)
        }
        XCTAssertEqual(value, 500, accuracy: 0.5)
    }

    func testApproachRespectsSpeedLimit() {
        let next = ScrollPhysics.approach(current: 0, target: 100_000, deltaTime: 0.1, maximumSpeed: 1000)
        XCTAssertEqual(next, 100, accuracy: 1e-9)
    }

    func testClamp() {
        XCTAssertEqual(ScrollPhysics.clamp(-5, minimum: 0, maximum: 10), 0)
        XCTAssertEqual(ScrollPhysics.clamp(15, minimum: 0, maximum: 10), 10)
        XCTAssertEqual(ScrollPhysics.clamp(5, minimum: 0, maximum: -1), 0)
    }
}

final class PreferencesTests: XCTestCase {
    func testRoundTrip() throws {
        var preferences = AppPreferences()
        preferences.teleprompter.fontSize = 48
        preferences.teleprompter.textColor = .warmYellow
        preferences.teleprompter.scrollMode = .voice
        preferences.recording.resolution = .uhd4K
        preferences.appearance = .dark
        let decoded = AppPreferences.decode(from: preferences.encoded())
        XCTAssertEqual(decoded, preferences)
    }

    func testMissingKeysFallBackToDefaults() {
        let json = #"{"teleprompter":{"fontSize":50},"appearance":"light"}"#
        let decoded = AppPreferences.decode(from: Data(json.utf8))
        XCTAssertEqual(decoded.teleprompter.fontSize, 50)
        XCTAssertEqual(decoded.teleprompter.wordsPerMinute, TeleprompterSettings().wordsPerMinute)
        XCTAssertEqual(decoded.recording, RecordingSettings())
        XCTAssertEqual(decoded.appearance, .light)
    }

    func testUnknownEnumValuesAndOutOfRangeNumbersAreRepaired() {
        let json = #"{"teleprompter":{"fontSize":5000,"scrollMode":"telepathy"},"recording":{"resolution":"8K"}}"#
        let decoded = AppPreferences.decode(from: Data(json.utf8))
        XCTAssertEqual(decoded.teleprompter.fontSize, TeleprompterSettings.fontSizeRange.upperBound)
        XCTAssertEqual(decoded.teleprompter.scrollMode, .automatic)
        XCTAssertEqual(decoded.recording.resolution, .hd1080)
    }

    func testGarbageDataGivesDefaults() {
        XCTAssertEqual(AppPreferences.decode(from: Data("nope".utf8)), AppPreferences())
        XCTAssertEqual(AppPreferences.decode(from: nil), AppPreferences())
    }
}

final class RGBAColorTests: XCTestCase {
    func testHexRoundTrip() {
        XCTAssertEqual(RGBAColor(hex: "#FFCC00")?.hexString, "#FFCC00")
        XCTAssertEqual(RGBAColor(hex: "000000"), .black)
        XCTAssertNil(RGBAColor(hex: "XYZ"))
        XCTAssertEqual(RGBAColor(hex: "FFFFFF80")?.alpha ?? 0, 128.0 / 255, accuracy: 1e-9)
    }

    func testContrast() {
        XCTAssertEqual(RGBAColor.contrastRatio(.white, .black), 21, accuracy: 0.01)
        XCTAssertEqual(RGBAColor.contrastRatio(.white, .white), 1, accuracy: 0.01)
    }

    func testComponentsAreClamped() {
        let color = RGBAColor(red: 2, green: -1, blue: .nan)
        XCTAssertEqual(color.red, 1)
        XCTAssertEqual(color.green, 0)
        XCTAssertEqual(color.blue, 0)
    }
}

final class EntitlementTests: XCTestCase {
    func testFreeProviderUnlocksNoPremiumFeatures() async {
        let provider = FreeEntitlementProvider()
        let tier = await provider.currentTier()
        XCTAssertEqual(tier, .free)
        XCTAssertTrue(provider.unlockedFeatures(for: tier).isEmpty)
        XCTAssertEqual(provider.unlockedFeatures(for: .premium), Set(PremiumFeature.allCases))
    }
}
