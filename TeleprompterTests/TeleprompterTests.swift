import XCTest
import SwiftData
import TeleprompterCore
@testable import Teleprompter

@MainActor
final class ScriptModelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        let schema = Schema([Script.self])
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        context = container.mainContext
    }

    override func tearDown() async throws {
        context = nil
        container = nil
    }

    func testNewScriptCountsWords() {
        let script = Script(title: "Intro", content: "Hello there, world.")
        XCTAssertEqual(script.wordCount, 3)
        XCTAssertEqual(script.displayTitle, "Intro")
    }

    func testUpdateRecountsAndTouchesDate() {
        let script = Script(title: "", content: "One two")
        let before = script.updatedAt
        XCTAssertTrue(script.update(content: "One two three four"))
        XCTAssertEqual(script.wordCount, 4)
        XCTAssertGreaterThanOrEqual(script.updatedAt, before)
        XCTAssertFalse(script.update(content: "One two three four"), "unchanged text is not an update")
    }

    func testDisplayTitleFallsBackToFirstLine() {
        let script = Script(title: "  ", content: "\n\nMy big announcement\nSecond line")
        XCTAssertEqual(script.displayTitle, "My big announcement")
        XCTAssertEqual(Script(title: "", content: "").displayTitle, "Untitled Script")
    }

    func testSuggestedTitleShortensLongLines() throws {
        let long = String(repeating: "word ", count: 30)
        let title = try XCTUnwrap(Script.suggestedTitle(for: long))
        XCTAssertLessThanOrEqual(title.count, 46)
        XCTAssertTrue(title.hasSuffix("…"))
    }

    func testPersistenceAndSearchPredicate() throws {
        context.insert(Script(title: "Product launch", content: "Introducing our new app"))
        context.insert(Script(title: "Weekly update", content: "Numbers are up this week"))
        try context.save()

        let query = "launch"
        let descriptor = FetchDescriptor<Script>(predicate: #Predicate { script in
            script.title.localizedStandardContains(query) || script.content.localizedStandardContains(query)
        })
        let results = try context.fetch(descriptor)
        XCTAssertEqual(results.map(\.title), ["Product launch"])
    }

    func testEmptyScriptsAreRemovedAtLaunch() throws {
        context.insert(Script())
        context.insert(Script(title: "Keep", content: ""))
        try context.save()
        SampleContent.removeEmptyScripts(in: context)
        let remaining = try context.fetch(FetchDescriptor<Script>())
        XCTAssertEqual(remaining.map(\.title), ["Keep"])
    }
}

@MainActor
final class PreferencesStoreTests: XCTestCase {
    func testChangesPersistAcrossInstances() throws {
        let suiteName = "PreferencesStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PreferencesStore(defaults: defaults)
        store.teleprompter.fontSize = 52
        store.recording.resolution = .uhd4K
        store.preferences.appearance = .dark

        let reloaded = PreferencesStore(defaults: defaults)
        XCTAssertEqual(reloaded.teleprompter.fontSize, 52)
        XCTAssertEqual(reloaded.recording.resolution, .uhd4K)
        XCTAssertEqual(reloaded.colorScheme, .dark)
    }

    func testResetKeepsNonStyleChoices() throws {
        let suiteName = "PreferencesStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = PreferencesStore(defaults: defaults)
        store.teleprompter.fontSize = 70
        store.teleprompter.scrollMode = .voice
        store.resetTeleprompterStyle()
        XCTAssertEqual(store.teleprompter.fontSize, TeleprompterSettings().fontSize)
        XCTAssertEqual(store.teleprompter.scrollMode, .voice)
    }
}

@MainActor
final class RecordingLibraryTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RecordingLibraryTests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAddAndDeleteRecording() async throws {
        let library = RecordingLibrary(rootDirectory: root)
        await library.load()
        XCTAssertTrue(library.items.isEmpty)

        let temporary = library.makeTemporaryRecordingURL()
        try Data(repeating: 7, count: 1_024).write(to: temporary)
        let item = try library.addRecording(
            from: temporary,
            draft: .init(duration: 12, pixelWidth: 1080, pixelHeight: 1920, frameRate: 30, scriptTitle: "Intro")
        )

        XCTAssertEqual(library.items.count, 1)
        XCTAssertEqual(item.fileSize, 1_024)
        XCTAssertEqual(item.resolutionDescription, "1080p · 30 fps")
        XCTAssertTrue(item.isPortrait)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.url(for: item).path))

        // A fresh instance reads the same index.
        let reloaded = RecordingLibrary(rootDirectory: root)
        await reloaded.load()
        XCTAssertEqual(reloaded.items.map(\.id), [item.id])
        XCTAssertEqual(reloaded.items.first?.scriptTitle, "Intro")

        reloaded.delete(item)
        XCTAssertTrue(reloaded.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reloaded.url(for: item).path))
    }

    func testReplaceVideoKeepsTheEntryAndUpdatesIt() async throws {
        let library = RecordingLibrary(rootDirectory: root)
        await library.load()
        let temporary = library.makeTemporaryRecordingURL()
        try Data(repeating: 1, count: 2_000).write(to: temporary)
        let item = try library.addRecording(
            from: temporary,
            draft: .init(duration: 10, pixelWidth: 1080, pixelHeight: 1920, frameRate: 30, scriptTitle: "Intro")
        )
        library.markSavedToPhotos(item)

        let edited = library.makeTemporaryExportURL()
        try Data(repeating: 2, count: 500).write(to: edited)
        let updated = try library.replaceVideo(
            of: item,
            with: edited,
            draft: .init(duration: 4, pixelWidth: 1080, pixelHeight: 1920, frameRate: 30, scriptTitle: "Intro")
        )

        XCTAssertEqual(updated.id, item.id)
        XCTAssertEqual(updated.duration, 4)
        XCTAssertEqual(updated.fileSize, 500)
        XCTAssertFalse(updated.savedToPhotos, "the copy in Photos is the old version")
        XCTAssertEqual(library.items.map(\.id), [item.id])
        XCTAssertEqual(try Data(contentsOf: library.url(for: item)), Data(repeating: 2, count: 500))
        XCTAssertFalse(FileManager.default.fileExists(atPath: edited.path))

        let reloaded = RecordingLibrary(rootDirectory: root)
        await reloaded.load()
        XCTAssertEqual(reloaded.items.first?.duration, 4)
    }

    func testEntriesForMissingFilesAreDropped() async throws {
        let library = RecordingLibrary(rootDirectory: root)
        let temporary = library.makeTemporaryRecordingURL()
        try Data([1, 2, 3]).write(to: temporary)
        let item = try library.addRecording(
            from: temporary,
            draft: .init(duration: 1, pixelWidth: 1920, pixelHeight: 1080, frameRate: 60, scriptTitle: nil)
        )
        try FileManager.default.removeItem(at: library.url(for: item))

        let reloaded = RecordingLibrary(rootDirectory: root)
        await reloaded.load()
        XCTAssertTrue(reloaded.items.isEmpty)
    }
}

final class RecordingItemTests: XCTestCase {
    func testResolutionDescriptions() {
        func item(_ width: Int, _ height: Int, _ fps: Int) -> RecordingItem {
            RecordingItem(id: UUID(), fileName: "a.mov", createdAt: .now, duration: 1, pixelWidth: width, pixelHeight: height, frameRate: fps, fileSize: 0, scriptTitle: nil, savedToPhotos: false)
        }
        XCTAssertEqual(item(3840, 2160, 60).resolutionDescription, "4K · 60 fps")
        XCTAssertEqual(item(720, 1280, 30).resolutionDescription, "720p · 30 fps")
        XCTAssertEqual(item(0, 0, 0).resolutionDescription, "Unknown")
    }
}
