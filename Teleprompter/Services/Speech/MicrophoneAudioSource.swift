import AVFoundation

/// Captures microphone audio with `AVAudioEngine` for Voice Follow when the
/// camera isn't running (Prompter Only mode). When recording video, audio
/// comes from the camera session instead, so the two never compete for the
/// microphone.
final class MicrophoneAudioSource {

    enum SourceError: LocalizedError {
        case noInput

        var errorDescription: String? {
            "No microphone input is available."
        }
    }

    private let engine = AVAudioEngine()
    private var isRunning = false
    private var handler: ((AVAudioPCMBuffer) -> Void)?
    private var interruptionObserver: NSObjectProtocol?

    deinit {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
    }

    /// - Parameter handler: Called on the audio thread with each buffer.
    func start(handler: @escaping (AVAudioPCMBuffer) -> Void) throws {
        stop()
        self.handler = handler

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers, .allowBluetooth])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        try startEngine()

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        }
    }

    func stop() {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SourceError.noInput }
        let handler = self.handler
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            handler?(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
    }

    /// Phone calls and Siri interrupt the audio session; resume afterwards.
    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            if isRunning {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
                isRunning = false
            }
        case .ended:
            try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            try? startEngine()
        @unknown default:
            break
        }
    }
}
