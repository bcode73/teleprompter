import AVFoundation
import Foundation
import Observation
import TeleprompterCore

/// Connects speech recognition to the script: transcripts go through
/// `VoiceFollowTracker`, and position changes are reported to the prompter.
///
/// The status is always truthful: "Listening" is only shown while the
/// recogniser is actually running, and any reason it can't run is shown
/// as-is so the user can switch to Auto Scroll.
@MainActor
@Observable
final class VoiceFollowController {

    enum Status: Equatable {
        case off
        case starting
        case listening
        case paused
        case unavailable(String)

        var title: String {
            switch self {
            case .off: return "Voice Follow off"
            case .starting: return "Starting…"
            case .listening: return "Listening"
            case .paused: return "Paused"
            case .unavailable: return "Voice Follow unavailable"
            }
        }
    }

    private(set) var status: Status = .off
    /// The last few recognised words, shown as live feedback.
    private(set) var recentWords = ""
    private(set) var position = 0

    /// Called when the tracker moves to a new word.
    @ObservationIgnored var onPositionChange: ((Int) -> Void)?

    @ObservationIgnored private var tracker: VoiceFollowTracker
    @ObservationIgnored private var microphone: MicrophoneAudioSource?
    @ObservationIgnored private let contextualStrings: [String]
    /// Feed camera audio here when recording video.
    let speech = SpeechRecognitionService()

    init(text: String, tokenIndex: TokenIndex) {
        tracker = VoiceFollowTracker(tokens: tokenIndex.tokens)
        contextualStrings = Self.distinctiveWords(in: text, tokens: tokenIndex.tokens)
        speech.onEvent = { @Sendable [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
    }

    /// Starts listening.
    /// - Parameters:
    ///   - usesCameraAudio: True when the camera session supplies audio via
    ///     `speech.append(_:)`; false to open the microphone directly.
    func start(localeIdentifier: String?, usesCameraAudio: Bool, permissions: PermissionCenter) async {
        guard status == .off || status.isUnavailable else { return }
        status = .starting

        let speechStatus = await permissions.request(.speechRecognition)
        let micStatus = await permissions.request(.microphone)
        guard speechStatus.isUsable else {
            status = .unavailable("Voice Follow needs Speech Recognition permission. You can allow it in Settings, or use Auto Scroll.")
            return
        }
        guard micStatus.isUsable else {
            status = .unavailable("Voice Follow needs Microphone permission. You can allow it in Settings, or use Auto Scroll.")
            return
        }

        do {
            try speech.start(localeIdentifier: localeIdentifier, contextualStrings: contextualStrings)
        } catch {
            status = .unavailable(error.localizedDescription)
            return
        }

        if !usesCameraAudio {
            let microphone = MicrophoneAudioSource()
            let speech = self.speech
            do {
                try microphone.start { @Sendable buffer in
                    speech.append(buffer)
                }
                self.microphone = microphone
            } catch {
                speech.stop()
                status = .unavailable("The microphone couldn't be started (\(error.localizedDescription)).")
                return
            }
        }
        if status == .starting { status = .listening }
    }

    func stop() {
        speech.stop()
        microphone?.stop()
        microphone = nil
        status = .off
        recentWords = ""
    }

    /// Reports a problem found outside the recogniser (for example, the
    /// camera has no microphone input), so the UI never shows "Listening"
    /// while nothing is being heard.
    func markUnavailable(_ reason: String) {
        stop()
        status = .unavailable(reason)
    }

    /// Stops following without stopping recognition, so resuming is instant.
    func pause() {
        if status == .listening { status = .paused }
    }

    func resume() {
        if status == .paused { status = .listening }
    }

    /// The user moved the text by hand: continue following from there.
    func reposition(toWord index: Int) {
        tracker.reset(to: index)
        position = tracker.position
    }

    // MARK: - Events

    private func handle(_ event: SpeechRecognitionService.Event) {
        switch event {
        case .listening:
            if status == .starting { status = .listening }
        case .transcript(let words, let isFinal):
            guard status == .listening else { return }
            recentWords = words.suffix(5).joined(separator: " ")
            if let newPosition = tracker.ingest(transcript: words, isFinal: isFinal) {
                position = newPosition
                onPositionChange?(newPosition)
            }
        case .failed(let message):
            microphone?.stop()
            microphone = nil
            status = .unavailable("Speech recognition stopped: \(message)")
        }
    }

    /// Unusual words (names, jargon) that help the recogniser.
    private static func distinctiveWords(in text: String, tokens: [ScriptToken]) -> [String] {
        let nsText = text as NSString
        var seen = Set<String>()
        var result: [String] = []
        for token in tokens {
            let word = nsText.substring(with: NSRange(location: token.utf16Range.lowerBound, length: token.utf16Range.count))
            let isLong = token.normalized.count >= 8
            let isProperNoun = word.first?.isUppercase == true && token.normalized.count >= 3
            guard isLong || isProperNoun, seen.insert(token.normalized).inserted else { continue }
            result.append(word)
            if result.count == 100 { break }
        }
        return result
    }
}

extension VoiceFollowController.Status {
    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }

    var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}
