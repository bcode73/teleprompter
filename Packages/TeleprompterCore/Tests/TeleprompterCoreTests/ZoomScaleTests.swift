import XCTest
@testable import TeleprompterCore

final class ZoomScaleTests: XCTestCase {
    func testDualWideCameraShowsUltraWideMainAndTwo() {
        // A dual wide camera: zoom 1 is the ultra wide, lens change at 2.
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 123, lensSwitchOvers: [2], startsAtUltraWide: true)
        XCTAssertEqual(scale.range, 0.5...10)
        XCTAssertEqual(scale.presets, [0.5, 1, 2])
        XCTAssertEqual(scale.deviceFactor(forDisplayZoom: 1), 2)
        XCTAssertEqual(scale.displayZoom(forDeviceFactor: 1), 0.5)
    }

    func testTripleCameraWithFiveTimesTelephoto() {
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 135, lensSwitchOvers: [2, 10], startsAtUltraWide: true)
        XCTAssertEqual(scale.presets, [0.5, 1, 2, 5])
        XCTAssertEqual(scale.range.upperBound, 25)
    }

    func testTripleCameraWithThreeTimesTelephotoHasNoExtraTwo() {
        // Older Pro phones: 0.5, 1, 2 (telephoto at 2), no crop button.
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 95, lensSwitchOvers: [2, 4], startsAtUltraWide: true)
        XCTAssertEqual(scale.presets, [0.5, 1, 2])
        XCTAssertEqual(scale.range.upperBound, 10)
    }

    func testSingleLensCamera() {
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 16, lensSwitchOvers: [], startsAtUltraWide: false)
        XCTAssertEqual(scale.range, 1...10)
        XCTAssertEqual(scale.presets, [1, 2])
        XCTAssertEqual(scale.deviceFactor(forDisplayZoom: 3), 3)
    }

    func testCameraWithoutZoom() {
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 1, lensSwitchOvers: [], startsAtUltraWide: false)
        XCTAssertFalse(scale.canZoom)
        XCTAssertEqual(scale.presets, [1])
        XCTAssertTrue(scale.ticks.isEmpty)
    }

    func testDraggingIsLogarithmicAndClamped() {
        let scale = ZoomScale(range: 0.5...10, presets: [0.5, 1, 2])
        // One doubling's worth of drag toward the start doubles the zoom.
        XCTAssertEqual(scale.zoom(from: 1, dragOffset: -100, pointsPerDoubling: 100), 2, accuracy: 0.001)
        XCTAssertEqual(scale.zoom(from: 2, dragOffset: 100, pointsPerDoubling: 100), 1, accuracy: 0.001)
        XCTAssertEqual(scale.zoom(from: 1, dragOffset: -10_000, pointsPerDoubling: 100), 10)
        XCTAssertEqual(scale.zoom(from: 1, dragOffset: 10_000, pointsPerDoubling: 100), 0.5)
        XCTAssertEqual(scale.position(of: 1, pointsPerDoubling: 100), 100, accuracy: 0.001)
        XCTAssertEqual(scale.position(of: 4, pointsPerDoubling: 100), 300, accuracy: 0.001)
    }

    func testDragSnapsToLensValues() {
        let scale = ZoomScale(range: 0.5...10, presets: [0.5, 1, 2])
        XCTAssertEqual(scale.zoom(from: 1.99, dragOffset: -0.1, pointsPerDoubling: 100), 2)
    }

    func testNearestAndNextPresets() {
        let scale = ZoomScale(range: 0.5...10, presets: [0.5, 1, 2, 5])
        XCTAssertEqual(scale.nearestPreset(to: 0.7), 0.5)
        XCTAssertEqual(scale.nearestPreset(to: 1.3), 1)
        XCTAssertEqual(scale.nearestPreset(to: 3.5), 5)
        XCTAssertEqual(scale.presetReached(by: 1.9), 1)
        XCTAssertEqual(scale.presetReached(by: 2), 2)
        XCTAssertEqual(scale.nextPreset(from: 1, upward: true), 2)
        XCTAssertEqual(scale.nextPreset(from: 5, upward: true), 10)
        XCTAssertEqual(scale.nextPreset(from: 1, upward: false), 0.5)
        XCTAssertEqual(scale.nextPreset(from: 0.5, upward: false), 0.5)
    }

    func testTicksLabelButtonsAndRoundNumbers() {
        let scale = ZoomScale(range: 0.5...25, presets: [0.5, 1, 2, 5])
        let ticks = scale.ticks
        XCTAssertEqual(ticks.first?.value, 0.5)
        XCTAssertEqual(ticks.last?.value, 25)
        XCTAssertEqual(ticks.compactMap(\.label), ["0.5", "1", "2", "5", "10", "15", "20", "25"])
        // Tenths below 2, halves to 10, whole numbers after.
        XCTAssertTrue(ticks.contains { abs($0.value - 1.3) < 0.001 })
        XCTAssertFalse(ticks.contains { abs($0.value - 2.3) < 0.001 })
        XCTAssertTrue(ticks.contains { abs($0.value - 7.5) < 0.001 })
        XCTAssertFalse(ticks.contains { abs($0.value - 12.5) < 0.001 })
        XCTAssertEqual(ticks.map(\.value), ticks.map(\.value).sorted())
    }

    func testLabels() {
        XCTAssertEqual(ZoomScale.shortLabel(0.5), "0.5")
        XCTAssertEqual(ZoomScale.shortLabel(2.04), "2")
        XCTAssertEqual(ZoomScale.shortLabel(2.44), "2.4")
        XCTAssertEqual(ZoomScale.buttonLabel(0.5), ".5")
        XCTAssertEqual(ZoomScale.buttonLabel(3), "3")
    }
}
