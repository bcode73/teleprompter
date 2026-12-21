import Foundation
import XCTest
@testable import TeleprompterCore

final class LUTCatalogTests: XCTestCase {
    private let hash = String(repeating: "ab", count: 32)

    private func json(version: Int = 1, file: String = "night-street/sodium-glow.cube", bytes: Int = 900_000, sha: String? = nil, id: String = "night-street/sodium-glow") -> Data {
        """
        {"version": \(version), "packs": [{"id": "night-street", "name": "Night Street", "summary": "City lights",
          "luts": [{"id": "\(id)", "name": "Sodium Glow", "file": "\(file)", "bytes": \(bytes),
                    "sha256": "\(sha ?? hash)", "swatch": ["#102030", "#ffcc99", "bad"]}]}]}
        """.data(using: .utf8)!
    }

    func testDecodesAValidCatalog() throws {
        let catalog = try LUTCatalog.decode(json())
        XCTAssertEqual(catalog.packs.count, 1)
        let lut = try XCTUnwrap(catalog.packs.first?.luts.first)
        XCTAssertEqual(lut.name, "Sodium Glow")
        XCTAssertEqual(catalog.packs[0].totalBytes, 900_000)
        XCTAssertEqual(lut.swatchColors.count, 2, "Malformed swatch colours are skipped")
        XCTAssertEqual(lut.swatchColors[0].r, 16.0 / 255, accuracy: 0.0001)
        let url = LUTCatalog.url(for: lut, base: URL(string: "https://example.com/luts/v1")!)
        XCTAssertEqual(url?.absoluteString, "https://example.com/luts/v1/night-street/sodium-glow.cube")
    }

    func testRefusesOtherVersionsAndGarbage() {
        XCTAssertThrowsError(try LUTCatalog.decode(json(version: 2))) {
            XCTAssertEqual($0 as? LUTCatalog.Problem, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try LUTCatalog.decode(Data("<html>".utf8))) {
            XCTAssertEqual($0 as? LUTCatalog.Problem, .unreadable)
        }
    }

    func testRefusesUnsafePathsSizesAndHashes() {
        for file in ["../secret.cube", "/etc/passwd.cube", "night-street/a.png", "a//b.cube", "Night/A.cube", "a/b/c/d.cube", "%2e%2e/x.cube"] {
            XCTAssertThrowsError(try LUTCatalog.decode(json(file: file)), file)
        }
        XCTAssertThrowsError(try LUTCatalog.decode(json(bytes: 0)))
        XCTAssertThrowsError(try LUTCatalog.decode(json(bytes: LUTCatalog.maximumFileBytes + 1)))
        XCTAssertThrowsError(try LUTCatalog.decode(json(sha: "xyz")))
        XCTAssertThrowsError(try LUTCatalog.decode(json(sha: String(repeating: "AB", count: 32))))
        XCTAssertThrowsError(try LUTCatalog.decode(json(id: "Night Street")))
    }

    func testDownloadedLUTsAreTrackedBySource() {
        var library = LookLibrary()
        let first = library.addImportedLUT(named: "Sodium Glow", sourceID: "night-street/sodium-glow")
        XCTAssertNotNil(first)
        XCTAssertNil(library.addImportedLUT(named: "Sodium Glow", sourceID: "night-street/sodium-glow"), "The same pack LUT isn't added twice")
        XCTAssertEqual(library.importedLUT(fromSource: "night-street/sodium-glow")?.id, first?.id)
        XCTAssertNotNil(library.addImportedLUT(named: "My File"))
        library.deleteImportedLUT(id: first!.id)
        XCTAssertNil(library.importedLUT(fromSource: "night-street/sodium-glow"))
    }

    func testSourceSurvivesSavingAndOldDataStillLoads() throws {
        var library = LookLibrary()
        library.addImportedLUT(named: "Pool Day", sourceID: "faded-summer/pool-day")
        let restored = try JSONDecoder().decode(LookLibrary.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(restored.importedLUTs.first?.sourceID, "faded-summer/pool-day")
        let old = try JSONDecoder().decode(ImportedLUT.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"Old"}"#.utf8))
        XCTAssertNil(old.sourceID)
    }

    func testTheGeneratedCatalogPassesTheChecks() throws {
        // tools/make_lut_packs.py writes this file; skip when it hasn't been run.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/luts/v1/catalog.json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("No generated catalog at \(url.path)") }
        let catalog = try LUTCatalog.decode(data)
        XCTAssertEqual(catalog.packs.count, 3)
        XCTAssertTrue(catalog.packs.allSatisfy { $0.luts.count == 6 })
        XCTAssertTrue(catalog.packs.flatMap(\.luts).allSatisfy { $0.swatchColors.count == 3 })
    }
}
