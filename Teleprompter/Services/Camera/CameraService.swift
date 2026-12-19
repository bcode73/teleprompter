import AVFoundation
import UIKit
import TeleprompterCore

/// Owns the capture session: camera and microphone inputs, video and audio
/// data outputs, and the movie writer.
///
/// Threading: session configuration runs on `sessionQueue` (it can block),
/// sample buffers arrive on `outputQueue`, which also owns the writer. Public
/// async methods hop to the right queue; events are delivered on the main
/// thread.
final class CameraService: NSObject, @unchecked Sendable {

    struct Configuration: Equatable, Sendable {
        var position: CameraPositionOption
        var resolution: VideoResolution
        var frameRate: FrameRateOption
        var codec: VideoCodecOption
        var stabilization: Bool
    }

    /// What the camera is actually capturing, which can be lower than
    /// requested when a camera doesn't support a combination.
    struct ActiveFormat {
        let device: AVCaptureDevice
        let resolution: VideoResolution
        let frameRate: Int
        let hasAudio: Bool
        let hasTorch: Bool
        /// True when the requested resolution or frame rate wasn't available.
        let isFallback: Bool

        var summary: String { "\(resolution.title) · \(frameRate) fps" }
    }

    enum Event {
        case interrupted(String)
        case interruptionEnded
        case runtimeError(String)
    }

    enum CameraError: LocalizedError {
        case noCamera
        case cannotAddInput
        case noSupportedFormat
        case notConfigured
        case notRecording
        case recordingSetupFailed

        var errorDescription: String? {
            switch self {
            case .noCamera: return "No camera is available on this device."
            case .cannotAddInput: return "The camera couldn't be started. Another app may be using it."
            case .noSupportedFormat: return "This camera doesn't support any of the recording formats."
            case .notConfigured: return "The camera isn't ready yet."
            case .notRecording: return "No recording is in progress."
            case .recordingSetupFailed: return "Recording couldn't be started with the current settings."
            }
        }
    }

    let session = AVCaptureSession()

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    private let sessionQueue = DispatchQueue(label: "Teleprompter.camera.session")
    private let outputQueue = DispatchQueue(label: "Teleprompter.camera.output", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var observers: [NSObjectProtocol] = []

    // sessionQueue state
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var activeFrameRate = 30

    // outputQueue state
    private var writer: MovieWriter?
    private var audioSampleHandler: ((CMSampleBuffer) -> Void)?
    private var outputHasAudio = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] note in
            self?.onEvent?(.interrupted(Self.describeInterruption(note)))
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            self?.onEvent?(.interruptionEnded)
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            self?.handleRuntimeError(note)
        })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Device discovery

    static func device(for position: CameraPositionOption) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position == .front ? .front : .back)
    }

    /// Resolutions and frame rates the camera supports, for settings UI.
    static func supportedOptions(for position: CameraPositionOption) -> [VideoResolution: [FrameRateOption]] {
        guard let device = device(for: position) else { return [:] }
        var options: [VideoResolution: [FrameRateOption]] = [:]
        for resolution in VideoResolution.allCases {
            let rates = FrameRateOption.allCases.filter { bestFormat(on: device, resolution: resolution, frameRate: $0.framesPerSecond) != nil }
            if !rates.isEmpty { options[resolution] = rates }
        }
        return options
    }

    static func bestFormat(on device: AVCaptureDevice, resolution: VideoResolution, frameRate: Int) -> AVCaptureDevice.Format? {
        let candidates = device.formats.filter { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard Int(dimensions.width) == resolution.width, Int(dimensions.height) == resolution.height else { return false }
            return format.videoSupportedFrameRateRanges.contains { range in
                range.minFrameRate <= Double(frameRate) + 0.01 && range.maxFrameRate >= Double(frameRate) - 0.01
            }
        }
        func score(_ format: AVCaptureDevice.Format) -> Int {
            var value = 0
            let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            if subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
                value += 4
            } else if subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
                value += 2
            }
            if !format.isVideoBinned { value += 1 }
            return value
        }
        return candidates.max { score($0) < score($1) }
    }

    /// The requested format, or the closest lower one the camera supports.
    static func selectFormat(on device: AVCaptureDevice, resolution: VideoResolution, frameRate: Int)
        -> (format: AVCaptureDevice.Format, resolution: VideoResolution, frameRate: Int)? {
        let resolutions = VideoResolution.allCases.filter { $0 <= resolution }.sorted(by: >)
        let rates = frameRate > 30 ? [frameRate, 30] : [frameRate]
        for candidateResolution in resolutions {
            for rate in rates {
                if let format = bestFormat(on: device, resolution: candidateResolution, frameRate: rate) {
                    return (format, candidateResolution, rate)
                }
            }
        }
        return nil
    }

    // MARK: - Configuration

    func configure(_ configuration: Configuration, includeAudio: Bool) async throws -> ActiveFormat {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                do {
                    let format = try self.configureOnSessionQueue(configuration, includeAudio: includeAudio)
                    continuation.resume(returning: format)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureOnSessionQueue(_ configuration: Configuration, includeAudio: Bool) throws -> ActiveFormat {
        guard let device = Self.device(for: configuration.position) else { throw CameraError.noCamera }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Camera input.
        if let existing = videoInput {
            session.removeInput(existing)
            videoInput = nil
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)
        videoInput = input

        // Microphone input (added once, kept across camera switches).
        if includeAudio, audioInput == nil,
           let microphone = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(micInput) {
            session.addInput(micInput)
            audioInput = micInput
        }

        // Outputs (added once).
        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            // Keep every frame while recording; the writer is fast enough.
            videoOutput.alwaysDiscardsLateVideoFrames = false
            videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }
        }
        if audioInput != nil, !session.outputs.contains(audioOutput) {
            audioOutput.setSampleBufferDelegate(self, queue: outputQueue)
            if session.canAddOutput(audioOutput) {
                session.addOutput(audioOutput)
            }
        }

        // Format and frame rate.
        guard let selection = Self.selectFormat(
            on: device,
            resolution: configuration.resolution,
            frameRate: configuration.frameRate.framesPerSecond
        ) else { throw CameraError.noSupportedFormat }

        session.sessionPreset = .inputPriority
        try device.lockForConfiguration()
        device.activeFormat = selection.format
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(selection.frameRate))
        device.activeVideoMinFrameDuration = frameDuration
        device.activeVideoMaxFrameDuration = frameDuration
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        device.unlockForConfiguration()
        activeFrameRate = selection.frameRate

        // Buffers stay in the sensor's native orientation (cheapest at 4K/60);
        // the writer records the rotation as metadata. The recording is not
        // mirrored, like the built-in Camera app's default.
        if let connection = videoOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
            }
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = false
            }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = configuration.stabilization ? .auto : .off
            }
        }

        let hasAudio = audioInput != nil && session.outputs.contains(audioOutput)
        outputQueue.sync { outputHasAudio = hasAudio }

        return ActiveFormat(
            device: device,
            resolution: selection.resolution,
            frameRate: selection.frameRate,
            hasAudio: hasAudio,
            hasTorch: device.hasTorch,
            isFallback: selection.resolution != configuration.resolution
                || selection.frameRate != configuration.frameRate.framesPerSecond
        )
    }

    // MARK: - Running

    func start() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                continuation.resume()
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if let device = self.videoInput?.device, device.hasTorch, device.torchMode != .off,
                   (try? device.lockForConfiguration()) != nil {
                    device.torchMode = .off
                    device.unlockForConfiguration()
                }
                if self.session.isRunning {
                    self.session.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    /// Turns the torch (the video "flash") on or off. Returns the new state.
    func setTorch(_ on: Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            sessionQueue.async {
                guard let device = self.videoInput?.device, device.hasTorch, device.isTorchAvailable,
                      (try? device.lockForConfiguration()) != nil else {
                    continuation.resume(returning: false)
                    return
                }
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
                continuation.resume(returning: on)
            }
        }
    }

    /// Receives every microphone sample buffer (for Voice Follow), on the
    /// output queue. Pass nil to stop.
    func setAudioSampleHandler(_ handler: ((CMSampleBuffer) -> Void)?) {
        outputQueue.async {
            self.audioSampleHandler = handler
        }
    }

    // MARK: - Recording

    /// - Parameter rotationAngle: Degrees clockwise to rotate the sensor's
    ///   landscape image to be level, from `AVCaptureDevice.RotationCoordinator`.
    func startRecording(to url: URL, rotationAngle: CGFloat, codec: VideoCodecOption) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            outputQueue.async {
                do {
                    let available = self.videoOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov)
                    let codecType: AVVideoCodecType = (codec == .hevc && available.contains(.hevc)) ? .hevc : .h264
                    guard let videoSettings = self.videoOutput.recommendedVideoSettings(
                        forVideoCodecType: codecType,
                        assetWriterOutputFileType: .mov
                    ) else { throw CameraError.recordingSetupFailed }
                    let audioSettings = self.outputHasAudio
                        ? self.audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any]
                        : nil
                    let radians = rotationAngle * .pi / 180
                    self.writer = try MovieWriter(
                        url: url,
                        videoSettings: videoSettings,
                        audioSettings: audioSettings,
                        transform: CGAffineTransform(rotationAngle: radians),
                        frameRate: self.activeFrameRate
                    )
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func pauseRecording() {
        outputQueue.async { self.writer?.pause() }
    }

    func resumeRecording() {
        outputQueue.async { self.writer?.resume() }
    }

    /// Seconds recorded so far, excluding pauses.
    func recordedDuration() async -> TimeInterval {
        await withCheckedContinuation { continuation in
            outputQueue.async {
                continuation.resume(returning: self.writer?.writtenDuration ?? 0)
            }
        }
    }

    func stopRecording() async -> Result<MovieWriter.Output, Error> {
        await withCheckedContinuation { continuation in
            outputQueue.async {
                guard let writer = self.writer else {
                    continuation.resume(returning: .failure(CameraError.notRecording))
                    return
                }
                self.writer = nil
                writer.finish { result in
                    continuation.resume(returning: result)
                }
            }
        }
    }

    // MARK: - Notifications

    private func handleRuntimeError(_ notification: Notification) {
        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
        if error?.code == .mediaServicesWereReset {
            // Recoverable: restart the session.
            sessionQueue.async {
                self.session.startRunning()
            }
            return
        }
        onEvent?(.runtimeError(error?.localizedDescription ?? "The camera stopped unexpectedly."))
    }

    private static func describeInterruption(_ notification: Notification) -> String {
        guard let raw = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
              let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
            return "The camera was interrupted."
        }
        switch reason {
        case .videoDeviceNotAvailableInBackground:
            return "The camera pauses while the app is in the background."
        case .audioDeviceInUseByAnotherClient:
            return "The microphone is being used by another app."
        case .videoDeviceInUseByAnotherClient:
            return "The camera is being used by another app."
        case .videoDeviceNotAvailableWithMultipleForegroundApps:
            return "The camera isn't available while multiple apps are on screen."
        case .videoDeviceNotAvailableDueToSystemPressure:
            return "The camera paused because the iPhone is too warm."
        @unknown default:
            return "The camera was interrupted."
        }
    }
}

// MARK: - Sample buffers

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput {
            writer?.appendVideo(sampleBuffer)
        } else if output === audioOutput {
            writer?.appendAudio(sampleBuffer)
            audioSampleHandler?(sampleBuffer)
        }
    }
}
