import XCTest
@testable import TeleprompterCore

final class SpeechLocaleMatcherTests: XCTestCase {
    private let onDevice = ["de-DE", "en-AU", "en-CA", "en-GB", "en-IN", "en-US", "es-ES", "es-MX", "fr-FR", "zh-CN", "zh-TW"]

    func testParsesDeviceAndRecogniserIdentifiers() {
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "en_NG"), .init(language: "en", region: "NG"))
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "en-US"), .init(language: "en", region: "US"))
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "en_US@rg=gbzzzz"), .init(language: "en", region: "US"))
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "zh-Hans_CN"), .init(language: "zh", region: "CN"))
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "es-419"), .init(language: "es", region: "419"))
        XCTAssertEqual(SpeechLocaleMatcher.parts(of: "fr"), .init(language: "fr", region: nil))
        XCTAssertNil(SpeechLocaleMatcher.parts(of: ""))
    }

    func testExactRegionWins() {
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "en_GB", available: onDevice), "en-GB")
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "en_US@rg=gbzzzz", available: onDevice), "en-US")
    }

    func testUnsupportedRegionFallsBackToTheSameLanguage() {
        // English (Nigeria) has no recogniser of its own.
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "en_NG", available: onDevice, likelyRegion: "US"), "en-US")
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "en_NG", available: onDevice), "en-AU", "stable choice without hints")
    }

    func testPreferredLanguagesGuideTheFallback() {
        let match = SpeechLocaleMatcher.bestMatch(for: "en_NG", available: onDevice, preferred: ["yo-NG", "en-GB"], likelyRegion: "US")
        XCTAssertEqual(match, "en-GB")
    }

    func testScriptsAndOtherLanguages() {
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "zh-Hans_CN", available: onDevice), "zh-CN")
        XCTAssertEqual(SpeechLocaleMatcher.bestMatch(for: "es_NG", available: onDevice, likelyRegion: "ES"), "es-ES")
        XCTAssertNil(SpeechLocaleMatcher.bestMatch(for: "yo_NG", available: onDevice))
    }
}
