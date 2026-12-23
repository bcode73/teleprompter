import XCTest
@testable import Teleprompter

final class LibraryIndexFileTests: XCTestCase {
    private struct Entry: Codable, Equatable { var name: String; var size: Int }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    func testOneBadEntryDoesNotLoseTheOthers() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"name":"a","size":1},{"name":"b"},{"name":"c","size":3}]"#.utf8).write(to: url)
        XCTAssertEqual(LibraryIndexFile.read(Entry.self, from: url), [Entry(name: "a", size: 1), Entry(name: "c", size: 3)])
    }

    func testAnUnreadableIndexIsKeptAsideNotOverwritten() throws {
        let url = temporaryFile()
        let backup = url.appendingPathExtension("unreadable")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: backup)
        }
        let garbage = Data("{not json".utf8)
        try garbage.write(to: url)
        XCTAssertEqual(LibraryIndexFile.read(Entry.self, from: url), [])
        XCTAssertEqual(try Data(contentsOf: backup), garbage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAMissingIndexIsEmpty() {
        XCTAssertEqual(LibraryIndexFile.read(Entry.self, from: temporaryFile()), [])
    }
}
