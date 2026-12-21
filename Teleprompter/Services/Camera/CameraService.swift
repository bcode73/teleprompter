import AVFoundation
import CoreImage
import UIKit
import TeleprompterCore

/// Owns the capture session: camera and microphone inputs, video and audio
/// data outputs, and the movie writer.
///
/// Two video outputs: one, stabilized if stabilization is on, feeds the
/// movie writer; the other, never stabilized, feeds the on-screen preview.
/// Stabilization works by holding frames back (a second or more in the
/// cinematic modes), so a preview drawn from the recorded frames would lag
/// behind real life. When a look is selected, `grader` applies it to both:
/// the preview shows the look exactly as it's recorded. The teleprompter is
/// never part of these frames.
///
/// Because recorded frames arrive late, `RecordingSequencer` lines up the
/// audio and the start, pause, resume and stop taps with the video's
/// timestamps, so a recording starts and ends exactly when it was tapped.
///
/// Threading: session configuration runs on `sessionQueue` (it can block);
/// recorded frames and audio arrive on `outputQueue`, which also owns the
/// writer; preview frames arrive on `previewQueue`. Public async methods hop
/// to the right queue; events are delivered on the main thread.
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
        /// Zoom as the user sees it (1 is the main lens, 0.5 the ultra
        /// wide), with the lens buttons and the dial's marks.
        let zoomScale: ZoomScale
        let supportsFocusPoint: Bool
        let supportsExposurePoint: Bool
        /// Exposure compensation range in EV; 0...0 when not supported.
        let exposureBiasRange: ClosedRange<Float>

        var summary: String { "\(resolution.title) · \(frameRate) fps" }
        var canZoom: Bool { zoomScale.canZoom }
    }

    enum Event {
        case interrupted(String)
        case interruptionEnded
        case runtimeError(String)
        /// The scene changed a lot since the last tap to focus.
        case subjectAreaChanged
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
    /// The look applied to the preview and the recording. Thread-safe.
    let grader = GradeRenderer()
    /// Draws the live preview. Thread-safe.
    let preview = GradedPreviewRenderer()

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    private let sessionQueue = DispatchQueue(label: "Teleprompter.camera.session")
    private let outputQueue = DispatchQueue(label: "Teleprompter.camera.output", qos: .userInitiated)
    private let previewQueue = DispatchQueue(label: "Teleprompter.camera.preview", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    /// Unstabilized frames for the screen (when the device can run two outputs).
    private let previewOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    /// How long to wait for the delayed video to reach the stop time before
    /// finishing with what has arrived.
    private static let stopTimeout: TimeInterval = 4
    private var observers: [NSObjectProtocol] = []

    /// The camera in use, for matching device notifications (any thread).
    private var currentDevice: AVCaptureDevice? {
        deviceLock.lock()
        defer { deviceLock.unlock() }
        return activeDevice
    }
    private let deviceLock = NSLock()
    private var activeDevice: AVCaptureDevice?

    // sessionQueue state
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var activeFrameRate = 30

    // outputQueue state
    private var writer: MovieWriter?
    private var sequencer: RecordingSequencer<MediaTime, CMSampleBuffer>?
    private var stopCompletion: ((Result<MovieWriter.Output, Error>) -> Void)?
    private var recordingNumber = 0
    private var audioSampleHandler: ((CMSampleBuffer) -> Void)?
    private var outputHasAudio = false
    private var frameNumber: UInt32 = 0
    /// False when the preview is drawn from the recorded frames because a
    /// second output couldn't be added.
    private var hasSeparatePreview = false

    // previewQueue state
    private var previewFrameNumber: UInt32 = 0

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
        observers.append(center.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let device = note.object as? AVCaptureDevice, device == self.currentDevice else { return }
            self.onEvent?(.subjectAreaChanged)
        })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Device discovery

    /// The cameras for a side, best first: on the back a multi-lens camera
    /// (so zoom moves between the ultra wide, wide and telephoto lenses,
    /// like the built-in Camera app), then the main lens alone.
    static func devices(for position: CameraPositionOption) -> [AVCaptureDevice] {
        let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position == .front ? .front : .back)
        guard position == .back else { return wide.map { [$0] } ?? [] }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera]
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back)
        let multiLens = types.lazy.compactMap { type in discovery.devices.first { $0.deviceType == type } }.first
        return [multiLens, wide].compactMap { $0 }
    }

    /// The camera to record with: the multi-lens camera when it offers the
    /// requested quality, else the main lens when that does, else the first.
    static func device(for position: CameraPositionOption, resolution: VideoResolution, frameRate: Int) -> AVCaptureDevice? {
        let candidates = devices(for: position)
        return candidates.first { bestFormat(on: $0, resolution: resolution, frameRate: frameRate) != nil } ?? candidates.first
    }

    /// Resolutions and frame rates the camera supports, for settings UI.
    static func supportedOptions(for position: CameraPositionOption) -> [VideoResolution: [FrameRateOption]] {
        let devices = devices(for: position)
        var options: [VideoResolution: [FrameRateOption]] = [:]
        for resolution in VideoResolution.allCases {
            let rates = FrameRateOption.allCases.filter { rate in
                devices.contains { bestFormat(on: $0, resolution: resolution, frameRate: rate.framesPerSecond) != nil }
            }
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
        guard let device = Self.device(
            for: configuration.position,
            resolution: configuration.resolution,
            frameRate: configuration.frameRate.framesPerSecond
        ) else { throw CameraError.noCamera }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Keep standard (Rec. 709) colour so the preview, the grading and the
        // file all agree.
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        // Camera input.
        if let existing = videoInput {
            session.removeInput(existing)
            videoInput = nil
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)
        videoInput = input
        deviceLock.lock()
        activeDevice = device
        deviceLock.unlock()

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
            // If grading ever falls behind, drop a frame rather than queue
            // them up (which would grow memory and latency).
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }
        }
        if !session.outputs.contains(previewOutput) {
            previewOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            previewOutput.alwaysDiscardsLateVideoFrames = true
            previewOutput.setSampleBufferDelegate(self, queue: previewQueue)
            if session.canAddOutput(previewOutput) {
                session.addOutput(previewOutput)
            }
        }
        let separatePreview = session.outputs.contains(previewOutput)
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
        if selection.format.supportedColorSpaces.contains(.sRGB) {
            device.activeColorSpace = .sRGB
        }
        let zoomScale = Self.zoomScale(for: device)
        if device.isRampingVideoZoom {
            device.cancelVideoZoomRamp()
        }
        device.videoZoomFactor = Self.deviceZoomFactor(forDisplayZoom: 1, scale: zoomScale, on: device)
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        device.isSubjectAreaChangeMonitoringEnabled = false
        device.setExposureTargetBias(0, completionHandler: nil)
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
                // Without a separate preview output the screen shows these
                // frames, so use the stabilization with the least delay.
                let stabilized: AVCaptureVideoStabilizationMode = separatePreview ? .auto : .standard
                connection.preferredVideoStabilizationMode = configuration.stabilization ? stabilized : .off
            }
        }
        if separatePreview, let connection = previewOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
            }
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = false
            }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
            }
        }

        let hasAudio = audioInput != nil && session.outputs.contains(audioOutput)
        outputQueue.sync {
            outputHasAudio = hasAudio
            hasSeparatePreview = separatePreview
        }

        return ActiveFormat(
            device: device,
            resolution: selection.resolution,
            frameRate: selection.frameRate,
            hasAudio: hasAudio,
            hasTorch: device.hasTorch,
            isFallback: selection.resolution != configuration.resolution
                || selection.frameRate != configuration.frameRate.framesPerSecond,
            zoomScale: zoomScale,
            supportsFocusPoint: device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus),
            supportsExposurePoint: device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose),
            exposureBiasRange: device.minExposureTargetBias...device.maxExposureTargetBias
        )
    }

    static func zoomScale(for device: AVCaptureDevice) -> ZoomScale {
        let startsAtUltraWide = device.deviceType == .builtInTripleCamera || device.deviceType == .builtInDualWideCamera
        return ZoomScale.camera(
            deviceMinimum: Double(device.minAvailableVideoZoomFactor),
            deviceMaximum: Double(device.maxAvailableVideoZoomFactor),
            lensSwitchOvers: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
            startsAtUltraWide: startsAtUltraWide
        )
    }

    private static func deviceZoomFactor(forDisplayZoom zoom: CGFloat, scale: ZoomScale, on device: AVCaptureDevice) -> CGFloat {
        let wanted = CGFloat(scale.deviceFactor(forDisplayZoom: Double(zoom)))
        return min(max(wanted, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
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

    /// Focuses and meters at a point (point-of-interest coordinates) and
    /// holds there until `resetFocus()`, so the shot doesn't shift while
    /// recording.
    func focus(at point: CGPoint) {
        sessionQueue.async {
            guard let device = self.videoInput?.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = point
                device.exposureMode = .autoExpose
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.unlockForConfiguration()
        }
    }

    /// Back to continuous focus and exposure across the whole frame.
    func resetFocus() {
        sessionQueue.async {
            guard let device = self.videoInput?.device, (try? device.lockForConfiguration()) != nil else { return }
            let centre = CGPoint(x: 0.5, y: 0.5)
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = centre }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = centre }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.isSubjectAreaChangeMonitoringEnabled = false
            device.unlockForConfiguration()
        }
    }

    /// Exposure compensation in EV (brighter above 0).
    func setExposureBias(_ bias: Float) {
        sessionQueue.async {
            guard let device = self.videoInput?.device, (try? device.lockForConfiguration()) != nil else { return }
            device.setExposureTargetBias(min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias), completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    /// Zooms to a value as the user sees it (1 is the main lens).
    /// `animated` ramps smoothly (for lens buttons); pinching and the dial
    /// set it directly.
    func setZoom(_ zoom: CGFloat, animated: Bool) {
        sessionQueue.async {
            guard let device = self.videoInput?.device, (try? device.lockForConfiguration()) != nil else { return }
            let clamped = Self.deviceZoomFactor(forDisplayZoom: zoom, scale: Self.zoomScale(for: device), on: device)
            if animated {
                device.ramp(toVideoZoomFactor: clamped, withRate: 6)
            } else {
                if device.isRampingVideoZoom {
                    device.cancelVideoZoomRamp()
                }
                device.videoZoomFactor = clamped
            }
            device.unlockForConfiguration()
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

    /// Starts writing to `url`. If `grader` has a look, every frame is
    /// recorded with it; the choice holds until the recording stops.
    /// - Parameter rotationAngle: Degrees clockwise to rotate the sensor's
    ///   landscape image to be level, from `AVCaptureDevice.RotationCoordinator`.
    func startRecording(to url: URL, rotationAngle: CGFloat, codec: VideoCodecOption) async throws {
        let startTime = captureClockNow()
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
                        ? self.audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
                        : nil
                    let radians = rotationAngle * .pi / 180
                    var renderedSize: CGSize?
                    if self.grader.isActive {
                        guard let width = videoSettings[AVVideoWidthKey] as? Int,
                              let height = videoSettings[AVVideoHeightKey] as? Int else {
                            throw CameraError.recordingSetupFailed
                        }
                        renderedSize = CGSize(width: width, height: height)
                    }
                    self.writer = try MovieWriter(
                        url: url,
                        videoSettings: videoSettings,
                        audioSettings: audioSettings,
                        transform: CGAffineTransform(rotationAngle: radians),
                        frameRate: self.activeFrameRate,
                        renderedFrameSize: renderedSize
                    )
                    self.sequencer = RecordingSequencer(startTime: MediaTime(time: startTime))
                    self.recordingNumber += 1
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func pauseRecording() {
        let time = MediaTime(time: captureClockNow())
        outputQueue.async { self.sequencer?.pause(at: time) }
    }

    func resumeRecording() {
        let time = MediaTime(time: captureClockNow())
        outputQueue.async { self.sequencer?.resume(at: time) }
    }

    /// Seconds recorded so far, excluding pauses.
    func recordedDuration() async -> TimeInterval {
        await withCheckedContinuation { continuation in
            outputQueue.async {
                continuation.resume(returning: self.writer?.writtenDuration ?? 0)
            }
        }
    }

    /// Stops at the moment of the call. The file is finished once the
    /// delayed video reaches that moment (or after `stopTimeout`).
    func stopRecording() async -> Result<MovieWriter.Output, Error> {
        let stopTime = MediaTime(time: captureClockNow())
        return await withCheckedContinuation { continuation in
            outputQueue.async {
                guard self.writer != nil, self.sequencer != nil, self.stopCompletion == nil else {
                    continuation.resume(returning: .failure(CameraError.notRecording))
                    return
                }
                self.stopCompletion = { continuation.resume(returning: $0) }
                self.sequencer?.stop(at: stopTime)
                let number = self.recordingNumber
                self.outputQueue.asyncAfter(deadline: .now() + Self.stopTimeout) {
                    // The camera stopped delivering frames: finish with what arrived.
                    guard self.recordingNumber == number, let actions = self.sequencer?.finishNow() else { return }
                    self.perform(actions, video: nil)
                }
            }
        }
    }

    /// Now, on the clock the capture timestamps use.
    private func captureClockNow() -> CMTime {
        CMClockGetTime(session.synchronizationClock ?? CMClockGetHostTimeClock())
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
        default:
            // Includes reasons added in newer iOS versions.
            return "The camera was interrupted."
        }
    }
}

// MARK: - Sample buffers

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === previewOutput {
            handlePreview(sampleBuffer)
        } else if output === videoOutput {
            handleVideo(sampleBuffer)
        } else if output === audioOutput {
            if sequencer != nil {
                // Held until the delayed video catches up, so copy the audio
                // out of the capture buffer pool.
                let sample = Self.copyAudio(sampleBuffer) ?? sampleBuffer
                sequencer?.addAudio(sample, at: MediaTime(time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
            }
            audioSampleHandler?(sampleBuffer)
        }
    }

    /// Draws an unstabilized frame on screen, with no delay.
    private func handlePreview(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        previewFrameNumber &+= 1
        let number = previewFrameNumber
        autoreleasepool {
            preview.render(CIImage(cvPixelBuffer: pixelBuffer), grader: grader, frameNumber: number)
        }
    }

    /// Records the frame (graded if the recording uses a look) along with
    /// any audio and taps from before it. Draws the preview too when there's
    /// no separate preview output; the recording comes first so a busy GPU
    /// drops preview frames, never recorded ones.
    private func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
        frameNumber &+= 1
        autoreleasepool {
            if let actions = sequencer?.video(at: MediaTime(time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))) {
                perform(actions, video: sampleBuffer)
            }
            if !hasSeparatePreview, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                preview.render(CIImage(cvPixelBuffer: pixelBuffer), grader: grader, frameNumber: frameNumber)
            }
        }
    }

    /// Carries out what the sequencer released, in order.
    private func perform(_ actions: [RecordingSequencer<MediaTime, CMSampleBuffer>.Action], video sampleBuffer: CMSampleBuffer?) {
        for action in actions {
            switch action {
            case .pause:
                writer?.pause()
            case .resume:
                writer?.resume()
            case .audio(let sample):
                writer?.appendAudio(sample)
            case .video:
                guard let writer, let sampleBuffer, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
                if writer.rendersFrames {
                    let grader = self.grader
                    let number = frameNumber
                    writer.appendRenderedVideo(at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) { destination in
                        Self.renderGraded(pixelBuffer, into: destination, grader: grader, frameNumber: number)
                    }
                } else {
                    writer.appendVideo(sampleBuffer)
                }
            case .finish:
                finishRecording()
            }
        }
    }

    private func finishRecording() {
        let writer = self.writer
        let completion = stopCompletion
        self.writer = nil
        sequencer = nil
        stopCompletion = nil
        recordingNumber += 1
        guard let writer else {
            completion?(.failure(CameraError.notRecording))
            return
        }
        writer.finish { result in
            completion?(result)
        }
    }

    /// A copy of an audio sample buffer with its own memory.
    private static func copyAudio(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetDataBuffer(sample),
              let format = CMSampleBufferGetFormatDescription(sample) else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateContiguous(
            allocator: kCFAllocatorDefault,
            sourceBuffer: source,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: 0,
            flags: kCMBlockBufferAlwaysCopyDataFlag,
            blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }

        var timingCount: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &timingCount)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: max(timingCount, 0))
        if timingCount > 0 {
            CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: timingCount, arrayToFill: &timing, entriesNeededOut: &timingCount)
        }
        var sizeCount: CMItemCount = 0
        CMSampleBufferGetSampleSizeArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &sizeCount)
        var sizes = [Int](repeating: 0, count: max(sizeCount, 0))
        if sizeCount > 0 {
            CMSampleBufferGetSampleSizeArray(sample, entryCount: sizeCount, arrayToFill: &sizes, entriesNeededOut: &sizeCount)
        }

        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(sample),
            sampleTimingEntryCount: timingCount,
            sampleTimingArray: timing,
            sampleSizeEntryCount: sizeCount,
            sampleSizeArray: sizes,
            sampleBufferOut: &copy
        )
        return status == noErr ? copy : nil
    }

    /// Renders one full-resolution graded frame and waits for the GPU, so
    /// the buffer is complete before it is handed to the encoder.
    private static func renderGraded(_ source: CVPixelBuffer, into destination: CVPixelBuffer, grader: GradeRenderer, frameNumber: UInt32) -> Bool {
        let image = CIImage(cvPixelBuffer: source)
        let graded = grader.apply(to: image, grainSeed: frameNumber)
        let target = CIRenderDestination(pixelBuffer: destination)
        target.colorSpace = GradingContext.videoColorSpace
        do {
            let task = try GradingContext.context.startTask(toRender: graded, from: image.extent, to: target, at: .zero)
            _ = try task.waitUntilCompleted()
            return true
        } catch {
            return false
        }
    }
}
