import AVFoundation
import Foundation
import Speech
import TeleprompterCore

/// Streams microphone audio into Apple's on-device speech recogniser.
///
/// Recognition is required to run on the device: audio never leaves the
/// iPhone, and voice follow keeps working offline. If on-device recognition
/// isn't available for the chosen language, the service refuses to start and
/// says why instead of silently falling back to server recognition.
///
/// Audio can be appended from any thread (the camera's capture queue or the
/// audio engine's tap). Control methods and events are main-thread only.
final class SpeechRecognitionService: @unchecked Sendable {

    enum Event {
        /// The words recognised so far in the current request, oldest first.
        case transcript(words: [String], isFinal: Bool)
        /// Recognition is running and receiving audio.
        case listening
        /// Recognition stopped unexpectedly and could not be restarted.
        case failed(String)
    }

    enum StartError: LocalizedError {
        case unsupportedLanguage(String)
        case onDeviceUnavailable(String)
        case temporarilyUnavailable

        var errorDescription: String? {
            switch self {
            case .unsupportedLanguage(let language):
                return "Speech recognition doesn't support \(language)."
            case .onDeviceUnavailable(let language):
                return "Speech recognition for \(language) isn't on this iPhone yet, and Voice Follow only listens on the device. iOS downloads it when Dictation is on (Settings > General > Keyboard > Enable Dictation). Then try again, or use Auto Scroll."
            case .temporarilyUnavailable:
                return "Speech recognition is temporarily unavailable. Try again in a moment, or use Auto Scroll."
            }
        }
    }

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    // Main-thread state.
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var isActive = false
    private var contextualStrings: [String] = []
    private var restartTimes: [Date] = []
    private var rotationTimer: Timer?
    private var hasReportedListening = false

    /// Requests longer than this are rotated so each transcript stays short
    /// and the recogniser's per-request limits are never hit.
    private let maximumRequestDuration: TimeInterval = 50

    deinit {
        rotationTimer?.invalidate()
        task?.cancel()
    }

    // MARK: - Availability

    static func displayName(for locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    /// The language the user asked for: their choice in Settings, or the
    /// device's language.
    static func resolvedLocale(identifier: String?) -> Locale {
        if let identifier, !identifier.isEmpty { return Locale(identifier: identifier) }
        return Locale.current
    }

    /// The recogniser locale to use for `identifier`: the closest locale
    /// with on-device recognition and the same language. The device locale
    /// often has no recogniser of its own (English with the region Nigeria
    /// is `en_NG`; Apple has `en-US`, `en-GB` and others), so an exact
    /// match is not required. Nil if no locale of that language works on
    /// this iPhone.
    static func recognitionLocale(identifier: String?) -> Locale? {
        let requested = resolvedLocale(identifier: identifier)
        if let exact = SFSpeechRecognizer(locale: requested), exact.supportsOnDeviceRecognition {
            return requested
        }
        let available = onDeviceLocales().map(\.identifier)
        let language = SpeechLocaleMatcher.parts(of: requested.identifier)?.language ?? ""
        let likely = SpeechLocaleMatcher.parts(of: Locale.Language(identifier: language).maximalIdentifier)?.region
        guard let match = SpeechLocaleMatcher.bestMatch(
            for: requested.identifier,
            available: available,
            preferred: Locale.preferredLanguages,
            likelyRegion: likely
        ) else { return nil }
        return Locale(identifier: match)
    }

    /// "Device Language" as shown in the language pickers, with the
    /// language it resolves to.
    static func deviceLanguageLabel() -> String {
        guard let locale = recognitionLocale(identifier: nil) else { return "Device Language" }
        return "Device Language: \(displayName(for: locale))"
    }

    /// Returns why voice follow can't run for this language, or nil if it can.
    /// Does not check authorisation.
    static func availabilityProblem(localeIdentifier: String?) -> StartError? {
        let requested = resolvedLocale(identifier: localeIdentifier)
        guard let locale = recognitionLocale(identifier: localeIdentifier) else {
            let language = SpeechLocaleMatcher.parts(of: requested.identifier)?.language
            let languageName = language.flatMap { Locale.current.localizedString(forLanguageCode: $0) } ?? displayName(for: requested)
            let hasRecogniser = SFSpeechRecognizer.supportedLocales().contains {
                SpeechLocaleMatcher.parts(of: $0.identifier)?.language == language
            }
            return hasRecogniser ? .onDeviceUnavailable(languageName) : .unsupportedLanguage(languageName)
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return .unsupportedLanguage(displayName(for: locale)) }
        guard recognizer.supportsOnDeviceRecognition else { return .onDeviceUnavailable(displayName(for: locale)) }
        guard recognizer.isAvailable else { return .temporarilyUnavailable }
        return nil
    }

    /// Languages with on-device recognition on this iPhone, sorted by name.
    /// Checking means creating a recogniser for every supported locale, so
    /// the list is kept for a short while; it changes only when iOS
    /// downloads or removes a language.
    static func onDeviceLocales() -> [Locale] {
        let now = Date()
        onDeviceCacheLock.lock()
        if let cached = onDeviceCache, now.timeIntervalSince(cached.date) < 20 {
            onDeviceCacheLock.unlock()
            return cached.locales
        }
        onDeviceCacheLock.unlock()
        let locales = SFSpeechRecognizer.supportedLocales()
            .filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
            .sorted { displayName(for: $0) < displayName(for: $1) }
        onDeviceCacheLock.lock()
        onDeviceCache = (now, locales)
        onDeviceCacheLock.unlock()
        return locales
    }

    private static let onDeviceCacheLock = NSLock()
    nonisolated(unsafe) private static var onDeviceCache: (date: Date, locales: [Locale])?

    // MARK: - Control

    /// - Parameter contextualStrings: Words from the script (names, jargon)
    ///   that help the recogniser.
    func start(localeIdentifier: String?, contextualStrings: [String]) throws {
        stop()
        if let problem = Self.availabilityProblem(localeIdentifier: localeIdentifier) {
            throw problem
        }
        guard let locale = Self.recognitionLocale(identifier: localeIdentifier),
              let recognizer = SFSpeechRecognizer(locale: locale) else {
            throw StartError.unsupportedLanguage(Self.displayName(for: Self.resolvedLocale(identifier: localeIdentifier)))
        }
        recognizer.queue = .main
        self.recognizer = recognizer
        self.contextualStrings = Array(contextualStrings.prefix(100))
        isActive = true
        restartTimes = []
        hasReportedListening = false
        startRequest()
    }

    func stop() {
        isActive = false
        rotationTimer?.invalidate()
        rotationTimer = nil
        lock.lock()
        let current = request
        request = nil
        lock.unlock()
        current?.endAudio()
        task?.cancel()
        task = nil
        recognizer = nil
    }

    // MARK: - Audio input (any thread)

    func append(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.appendAudioSampleBuffer(sampleBuffer)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.append(buffer)
    }

    // MARK: - Requests

    private func startRequest() {
        guard isActive, let recognizer else { return }

        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.shouldReportPartialResults = true
        newRequest.requiresOnDeviceRecognition = true
        newRequest.taskHint = .dictation
        newRequest.contextualStrings = contextualStrings
        newRequest.addsPunctuation = false

        lock.lock()
        request = newRequest
        lock.unlock()

        task = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
            // Delivered on the main queue (recognizer.queue).
            guard let self else { return }
            if let result {
                // A rotated request's late final result describes speech
                // that has already been followed; only the current request
                // drives the position.
                if self.isCurrent(newRequest) {
                    let words = result.bestTranscription.segments.map(\.substring)
                    if !self.hasReportedListening {
                        self.hasReportedListening = true
                        self.onEvent?(.listening)
                    }
                    self.onEvent?(.transcript(words: words, isFinal: result.isFinal))
                }
                if result.isFinal {
                    self.requestEnded(newRequest, error: nil)
                }
            } else if let error {
                self.requestEnded(newRequest, error: error)
            }
        }

        rotationTimer?.invalidate()
        rotationTimer = Timer.scheduledTimer(withTimeInterval: maximumRequestDuration, repeats: false) { [weak self] _ in
            self?.rotateRequest()
        }

        // Report that we're listening as soon as the task exists; the
        // recogniser itself only reports once it has heard something.
        if !hasReportedListening {
            hasReportedListening = true
            onEvent?(.listening)
        }
    }

    /// Ends the current request gracefully (its final result still arrives)
    /// and starts a fresh one.
    private func rotateRequest() {
        guard isActive else { return }
        lock.lock()
        let current = request
        lock.unlock()
        current?.endAudio()
        startRequest()
    }

    private func isCurrent(_ candidate: SFSpeechAudioBufferRecognitionRequest) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return request === candidate
    }

    private func requestEnded(_ endedRequest: SFSpeechAudioBufferRecognitionRequest, error: Error?) {
        let isCurrent = isCurrent(endedRequest)
        // Only the current request's end needs a restart; rotated requests
        // finishing late are expected.
        guard isActive, isCurrent else { return }

        // Recognition requests end on long silences and after errors such as
        // "no speech detected"; restart, unless it keeps failing.
        let now = Date()
        restartTimes = restartTimes.filter { now.timeIntervalSince($0) < 10 } + [now]
        if restartTimes.count > 5 {
            let message = (error as NSError?)?.localizedDescription ?? "Speech recognition stopped."
            stop()
            onEvent?(.failed(message))
            return
        }
        startRequest()
    }
}
