import CryptoKit
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Serves canned responses for the LUT pack tests.
final class FakeLUTServer: URLProtocol {
    nonisolated(unsafe) static var files: [String: Data] = [:]
    nonisolated(unsafe) static var requests: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        Self.requests.append(path)
        let data = Self.files[path]
        let response = HTTPURLResponse(url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class LUTPackDownloadTests: XCTestCase {
    private func cube(_ title: String) -> Data {
        var lines = ["TITLE \"\(title)\"", "LUT_3D_SIZE 2"]
        for b in 0...1 { for g in 0...1 { for r in 0...1 { lines.append("\(r) \(g) \(b)") } } }
        return Data(lines.joined(separator: "\n").utf8)
    }

    private func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    func testDownloadsChecksAndStoresAPack() async throws {
        let good = cube("Good")
        let other = cube("Other")
        let tampered = cube("Tampered")
        let catalog = """
        {"version": 1, "packs": [{"id": "test", "name": "Test Pack", "summary": "", "luts": [
          {"id": "test/good", "name": "Good", "file": "test/good.cube", "bytes": \(good.count), "sha256": "\(hex(good))", "swatch": []},
          {"id": "test/other", "name": "Other", "file": "test/other.cube", "bytes": \(other.count), "sha256": "\(hex(other))", "swatch": []},
          {"id": "test/bad", "name": "Bad", "file": "test/bad.cube", "bytes": \(tampered.count), "sha256": "\(hex(good))", "swatch": []}
        ]}]}
        """
        FakeLUTServer.files = [
            "/luts/v1/catalog.json": Data(catalog.utf8),
            "/luts/v1/test/good.cube": good,
            "/luts/v1/test/other.cube": other,
            "/luts/v1/test/bad.cube": tampered,
        ]
        FakeLUTServer.requests = []

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lut-packs-\(UUID().uuidString)"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let looks = LooksStore(defaults: defaults, luts: LUTStore(directory: folder))
        let downloader = LUTPackDownloader(base: URL(string: "https://example.test/luts/v1/")!) {
            $0.protocolClasses = [FakeLUTServer.self]
        }

        await downloader.loadCatalog()
        guard case .loaded(let loaded) = downloader.state else { return XCTFail("Catalog didn't load: \(downloader.state)") }
        let pack = try XCTUnwrap(loaded.packs.first)

        let first = await downloader.download(pack, into: looks)
        XCTAssertEqual(first?.name, "Good")
        XCTAssertEqual(downloader.downloadedCount(pack, in: looks.library), 2, "The file whose hash doesn't match is refused")
        XCTAssertNil(looks.library.importedLUT(fromSource: "test/bad"))
        XCTAssertNotNil(downloader.message, "The failure is reported")
        XCTAssertNotNil(looks.luts.load(try XCTUnwrap(first?.id)), "The table is stored on disk")

        // A second run only fetches what's missing.
        FakeLUTServer.requests = []
        downloader.message = nil
        await downloader.download(pack, into: looks)
        XCTAssertEqual(FakeLUTServer.requests, ["/luts/v1/test/bad.cube"])
        XCTAssertEqual(looks.library.importedLUTs.count, 2)

        downloader.remove(pack, from: looks)
        XCTAssertTrue(looks.library.importedLUTs.isEmpty)
    }

    func testOfflineAndBadCatalogsShowAReason() async {
        FakeLUTServer.files = ["/luts/v1/catalog.json": Data(#"{"version": 9, "packs": []}"#.utf8)]
        let downloader = LUTPackDownloader(base: URL(string: "https://example.test/luts/v1/")!) {
            $0.protocolClasses = [FakeLUTServer.self]
        }
        await downloader.loadCatalog()
        XCTAssertEqual(downloader.state, .failed(LUTCatalog.Problem.unsupportedVersion(9).description))

        FakeLUTServer.files = [:]
        let missing = LUTPackDownloader(base: URL(string: "https://example.test/luts/v1/")!) {
            $0.protocolClasses = [FakeLUTServer.self]
        }
        await missing.loadCatalog()
        if case .failed = missing.state {} else { XCTFail("A 404 should fail: \(missing.state)") }
    }
}
