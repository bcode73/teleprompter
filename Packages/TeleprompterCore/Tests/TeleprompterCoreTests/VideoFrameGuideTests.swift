import XCTest
@testable import TeleprompterCore

final class VideoFrameGuideTests: XCTestCase {
    func testWidescreenInALandscapeFrameLeavesBarsTopAndBottom() throws {
        let rect = try XCTUnwrap(VideoFrameGuide.widescreen.rect(inWidth: 1920, height: 1080))
        XCTAssertEqual(rect.width, 1920)
        XCTAssertEqual(rect.height, 1920 / 2.39, accuracy: 0.001)
        XCTAssertEqual(rect.x, 0)
        XCTAssertEqual(rect.y, (1080 - 1920 / 2.39) / 2, accuracy: 0.001)
    }

    func testFeedInAPortraitFrameKeepsTheWidth() throws {
        let rect = try XCTUnwrap(VideoFrameGuide.feed.rect(inWidth: 1080, height: 1920))
        XCTAssertEqual(rect.width, 1080)
        XCTAssertEqual(rect.height, 1350, accuracy: 0.001)
        XCTAssertEqual(rect.y, 285, accuracy: 0.001)
    }

    func testVerticalInALandscapeFrameKeepsTheHeight() throws {
        let rect = try XCTUnwrap(VideoFrameGuide.vertical.rect(inWidth: 1920, height: 1080))
        XCTAssertEqual(rect.height, 1080)
        XCTAssertEqual(rect.width, 607.5, accuracy: 0.001)
        XCTAssertEqual(rect.x, (1920 - 607.5) / 2, accuracy: 0.001)
    }

    func testNothingToMarkWhenOffOrTheFrameAlreadyHasTheShape() {
        XCTAssertNil(VideoFrameGuide.off.rect(inWidth: 1080, height: 1920))
        XCTAssertNil(VideoFrameGuide.vertical.rect(inWidth: 1080, height: 1920))
        XCTAssertNil(VideoFrameGuide.square.rect(inWidth: 500, height: 502))
        XCTAssertNil(VideoFrameGuide.square.rect(inWidth: 0, height: 100))
    }

    func testEveryGuideHasATitleAndOldSettingsDecode() throws {
        XCTAssertEqual(Set(VideoFrameGuide.allCases.map(\.title)).count, VideoFrameGuide.allCases.count)
        // Settings saved before the guides existed keep working.
        let old = #"{"camera":"back","resolution":"hd720"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(RecordingSettings.self, from: old)
        XCTAssertEqual(decoded.camera, .back)
        XCTAssertEqual(decoded.frameGuide, .off)
        XCTAssertFalse(decoded.showsGrid)
        XCTAssertFalse(decoded.showsLevel)
        var changed = RecordingSettings()
        changed.frameGuide = .widescreen
        changed.showsGrid = true
        let roundTrip = try JSONDecoder().decode(RecordingSettings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(roundTrip, changed)
    }
}
