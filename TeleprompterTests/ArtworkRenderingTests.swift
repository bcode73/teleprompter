import SwiftUI
import UIKit
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Renders the home artwork and the zoom dial off screen. Checks that they
/// draw real pictures (not blank frames) and, when SNAPSHOT_DIR is set,
/// saves PNGs so the design can be reviewed from CI.
@MainActor
final class ArtworkRenderingTests: XCTestCase {

    func testHomeTilesDrawCinematicPictures() throws {
        let view = VStack(spacing: 12) {
            CaptureTile(
                title: "Photo",
                subtitle: "Cinematic looks, live",
                scene: .night,
                height: 210,
                readoutLeading: "ƒ1.8  1/125  ISO 200",
                readoutTrailing: "4:3  HEIF",
                showsRec: false
            ) {}
            HStack(spacing: 12) {
                CaptureTile(title: "Video", subtitle: "Record with a look", scene: .goldenHour, height: 180,
                            readoutLeading: "REC", readoutTrailing: "4K  24", showsRec: true) {}
                CaptureTile(title: "Prompter", subtitle: "Read on camera", scene: .stage, height: 180,
                            readoutLeading: "140 WPM", readoutTrailing: "", showsRec: false, showsScript: true) {}
            }
            HStack(spacing: 8) {
                ForEach(LookSample.all) { LookSampleFrame(sample: $0) }
            }
            FilmStripPlaceholder()
                .frame(height: 92)
        }
        .padding(20)
        .frame(width: 390)
        .background(Color.black)
        .environment(\.colorScheme, .dark)

        let image = try render(view, named: "home-tiles")
        XCTAssertGreaterThan(image.width, 300)
        XCTAssertGreaterThan(colourVariety(of: image), 40, "The tiles should be pictures, not flat colour")
    }

    func testZoomDialAndButtonsDraw() throws {
        let scale = ZoomScale.camera(deviceMinimum: 1, deviceMaximum: 135, lensSwitchOvers: [2, 10], startsAtUltraWide: true)
        let view = VStack(spacing: 28) {
            ZoomControl(scale: scale, zoom: 1, onSelect: { _ in }, onDrag: { _ in })
            ZoomDial(scale: scale, zoom: 1.6, axis: .horizontal)
                .frame(width: 320, height: 62)
            ZoomDial(scale: scale, zoom: 7.5, axis: .horizontal)
                .frame(width: 320, height: 62)
        }
        .padding(30)
        .background(Color(white: 0.25))
        .environment(\.colorScheme, .dark)

        let image = try render(view, named: "zoom")
        XCTAssertGreaterThan(colourVariety(of: image), 4)
    }

    // MARK: - Helpers

    private func render(_ view: some View, named name: String) throws -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "Nothing was drawn")
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], !directory.isEmpty {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try XCTUnwrap(UIImage(cgImage: image).pngData())
            try data.write(to: folder.appendingPathComponent(name + ".png"))
        }
        return image
    }

    /// How many distinct coarse colours appear in a sample of the picture.
    private func colourVariety(of image: CGImage) -> Int {
        let width = 64, height = 64
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var colours = Set<Int>()
        for index in stride(from: 0, to: pixels.count, by: 4) {
            colours.insert(Int(pixels[index] >> 4) << 8 | Int(pixels[index + 1] >> 4) << 4 | Int(pixels[index + 2] >> 4))
        }
        return colours.count
    }
}
