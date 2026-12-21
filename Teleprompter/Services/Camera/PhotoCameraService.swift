import AVFoundation
import CoreImage
import UIKit
import TeleprompterCore

/// The photo camera: a capture session with a photo output for
/// full-resolution stills and a video data output for the live, graded
/// preview (drawn by `GradedPreviewRenderer` with the same look engine that
/// later renders the photo, in Display P3).
///
/// Every capture setting is checked against what the current camera
/// supports before use: AVFoundation raises an exception (a crash) for
/// unsupported combinations, so unsupported options are reported as
/// unavailable instead.
///
/// Threading: configuration and device changes run on `sessionQueue`,
/// frames arrive on `outputQueue`. Events are delivered on the main thread.
final class PhotoCameraService: NSObject, @unchecked Sendable {

    /// What the current camera can do, for the controls.
    struct Capabilities: @unchecked Sendable, Equatable {
        /// The camera in use (for the rotation coordinator). Only read on
        /// the main actor after configuration.
        var device: AVCaptureDevice?
        var position: CameraPositionOption = .back
        var formats: Set<PhotoFormatOption> = [.jpeg]
        var flashModes: Set<FlashOption> = [.off]
        var supportsCustomWhiteBalance = false
        var supportsFocusPoint = false
        var supportsExposurePoint = false
        var exposureBiasRange: ClosedRange<Float> = 0...0
        /// Zoom factors as shown to the user (1 = the main wide lens).
        var displayZoomRange: ClosedRange<CGFloat> = 1...1
        /// Lens switch points shown as zoom buttons (e.g. 0.5, 1, 2, 3).
        var zoomPresets: [CGFloat] = [1]
        var maxPhotoDimensions = CMVideoDimensions(width: 0, height: 0)

        var megapixels: Int {
            Int((Double(maxPhotoDimensions.width) * Double(maxPhotoDimensions.height) / 1_000_000).rounded())
        }

        static func == (lhs: Capabilities, rhs: Capabilities) -> Bool {
            lhs.device === rhs.device && lhs.position == rhs.position && lhs.formats == rhs.formats && lhs.flashModes == rhs.flashModes
                && lhs.supportsCustomWhiteBalance == rhs.supportsCustomWhiteBalance
                && lhs.supportsFocusPoint == rhs.supportsFocusPoint && lhs.exposureBiasRange == rhs.exposureBiasRange
                && lhs.displayZoomRange == rhs.displayZoomRange && lhs.zoomPresets == rhs.zoomPresets
                && lhs.maxPhotoDimensions.width == rhs.maxPhotoDimensions.width
                && lhs.maxPhotoDimensions.height == rhs.maxPhotoDimensions.height
        }
    }

    /// The captured file: the processed photo (HEIF/JPEG) or a DNG.
    struct CapturedPhoto: Sendable {
        let data: Data
        let fileExtension: String
    }

    enum Event {
        case interrupted(String)
        case interruptionEnded
        case runtimeError(String)
        /// The scene changed after a tap to focus; focus is continuous again.
        case subjectAreaChanged
    }

    enum CameraError: LocalizedError {
        case noCamera
        case cannotAddInput
        case cannotAddOutput
        case notConfigured
        case captureFailed(String)
        case busy

        var errorDescription: String? {
            switch self {
            case .noCamera: return "No camera is available on this device."
            case .cannotAddInput: return "The camera couldn't be started. Another app may be using it."
            case .cannotAddOutput: return "This camera can't take photos right now."
            case .notConfigured: return "The camera isn't ready yet."
            case .captureFailed(let reason): return "The photo couldn't be taken. \(reason)"
            case .busy: return "The camera is still saving the last photo."
            }
        }
    }

    let session = AVCaptureSession()
    /// The look shown in the preview (photos get it from their recipe).
    let grader = GradeRenderer(colorSpace: GradingContext.photoColorSpace)
    let preview = GradedPreviewRenderer(displayColorSpace: GradingContext.photoColorSpace)

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    private let sessionQueue = DispatchQueue(label: "Studio.photo.session")
    private let outputQueue = DispatchQueue(label: "Studio.photo.output", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var observers: [NSObjectProtocol] = []

    // sessionQueue state
    private var input: AVCaptureDeviceInput?
    /// Display zoom = device zoom factor ÷ this (2 on cameras with an
    /// ultra-wide lens, where the device's 1× is the ultra-wide).
    private var zoomDisplayDivisor: CGFloat = 1
    private var inProgress: [Int64: PhotoCaptureDelegate] = [:]
    private var proRAWEnabled = false

    // outputQueue state
    private var frameNumber: UInt32 = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.onEvent?(.interrupted("The camera was interrupted."))
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            self?.onEvent?(.interruptionEnded)
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.resetFocus()
            self?.onEvent?(.subjectAreaChanged)
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            guard let self else { return }
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            if error?.code == .mediaServicesWereReset {
                self.sessionQueue.async { self.session.startRunning() }
            } else {
                self.onEvent?(.runtimeError(error?.localizedDescription ?? "The camera stopped unexpectedly."))
            }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: - Devices

    /// The best camera for a side: on the back, a multi-lens camera (so
    /// zooming moves between the ultra-wide, wide and telephoto lenses),
    /// unless `singleLens` asks for the main lens alone (Bayer RAW is only
    /// offered by single-lens cameras).
    static func device(for position: CameraPositionOption, singleLens: Bool = false) -> AVCaptureDevice? {
        if position == .front || singleLens {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position == .front ? .front : .back)
        }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back)
        for type in types {
            if let device = discovery.devices.first(where: { $0.deviceType == type }) { return device }
        }
        return nil
    }

    /// The 4:3 format with the highest photo quality and resolution, with a
    /// video feed small enough for a smooth graded preview.
    static func bestPhotoFormat(on device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        func pixels(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) }
        let candidates = device.formats.filter { format in
            let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            guard subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || subtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return false }
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard d.height > 0, abs(Double(d.width) / Double(d.height) - 4.0 / 3.0) < 0.01 else { return false }
            return format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 29 }
        }
        func score(_ format: AVCaptureDevice.Format) -> (Int, Int, Int, Int) {
            let maxPhoto = format.supportedMaxPhotoDimensions.map(pixels).max() ?? 0
            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            // Prefer a preview feed near 1920 wide over a full-sensor feed.
            let feedPenalty = -abs(Int(video.width) - 1920)
            let fullRange = CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 1 : 0
            return (format.isHighestPhotoQualitySupported ? 1 : 0, maxPhoto, feedPenalty, fullRange)
        }
        return candidates.max { score($0) < score($1) }
    }

    // MARK: - Configuration

    /// Sets up the session for a camera. Returns what it can do.
    /// - Parameters:
    ///   - wantsProRAW: Turns on Apple ProRAW where supported.
    ///   - singleLens: Uses the main lens alone (for Bayer RAW).
    func configure(position: CameraPositionOption, wantsProRAW: Bool, singleLens: Bool = false) async throws -> Capabilities {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                do {
                    continuation.resume(returning: try self.configureOnSessionQueue(position: position, wantsProRAW: wantsProRAW, singleLens: singleLens))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureOnSessionQueue(position: CameraPositionOption, wantsProRAW: Bool, singleLens: Bool) throws -> Capabilities {
        guard let device = Self.device(for: position, singleLens: singleLens) else { throw CameraError.noCamera }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Photos are captured in wide colour (Display P3) where supported.
        session.automaticallyConfiguresCaptureDeviceForWideColor = true

        if let existing = input {
            session.removeInput(existing)
            input = nil
        }
        let newInput = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(newInput) else { throw CameraError.cannotAddInput }
        session.addInput(newInput)
        input = newInput

        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else { throw CameraError.cannotAddOutput }
            session.addOutput(photoOutput)
        }
        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: outputQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        }

        if let format = Self.bestPhotoFormat(on: device) {
            session.sessionPreset = .inputPriority
            try device.lockForConfiguration()
            device.activeFormat = format
            device.unlockForConfiguration()
        } else if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }

        // Full resolution and the best processing the camera offers.
        if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            photoOutput.maxPhotoDimensions = largest
        }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if photoOutput.isAppleProRAWSupported {
            photoOutput.isAppleProRAWEnabled = wantsProRAW
        }
        proRAWEnabled = photoOutput.isAppleProRAWEnabled

        try device.lockForConfiguration()
        if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        device.isSubjectAreaChangeMonitoringEnabled = true
        device.setExposureTargetBias(0, completionHandler: nil)
        // Start at the main lens (1×).
        zoomDisplayDivisor = Self.zoomDisplayDivisor(for: device)
        let startZoom = min(max(zoomDisplayDivisor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        device.videoZoomFactor = startZoom
        device.unlockForConfiguration()

        // Preview frames stay in sensor orientation; the renderer turns them.
        if let connection = videoOutput.connection(with: .video) {
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
            if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
        }
        return capabilities(for: device, position: position)
    }

    private static func zoomDisplayDivisor(for device: AVCaptureDevice) -> CGFloat {
        switch device.deviceType {
        case .builtInTripleCamera, .builtInDualWideCamera:
            return device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat(truncating: $0) } ?? 2
        default:
            return 1
        }
    }

    private func capabilities(for device: AVCaptureDevice, position: CameraPositionOption) -> Capabilities {
        var caps = Capabilities(device: device, position: position)
        caps.formats = [.jpeg]
        if photoOutput.availablePhotoCodecTypes.contains(.hevc) { caps.formats.insert(.heif) }
        if photoOutput.availableRawPhotoPixelFormatTypes.contains(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) {
            caps.formats.insert(.raw)
        }
        if photoOutput.isAppleProRAWSupported { caps.formats.insert(.proRAW) }
        caps.flashModes = [.off]
        for mode in photoOutput.supportedFlashModes {
            switch mode {
            case .auto: caps.flashModes.insert(.auto)
            case .on: caps.flashModes.insert(.on)
            default: break
            }
        }
        caps.supportsCustomWhiteBalance = device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        caps.supportsFocusPoint = device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus)
        caps.supportsExposurePoint = device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose)
        caps.exposureBiasRange = max(device.minExposureTargetBias, -3)...min(device.maxExposureTargetBias, 3)
        let divisor = zoomDisplayDivisor
        let minZoom = device.minAvailableVideoZoomFactor / divisor
        let maxZoom = min(device.maxAvailableVideoZoomFactor, 10 * divisor) / divisor
        caps.displayZoomRange = minZoom...max(minZoom, maxZoom)
        var presets: [CGFloat] = [minZoom]
        presets += device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) / divisor }
        if presets.count == 1, maxZoom >= 2 { presets.append(2) }
        caps.zoomPresets = Array(Set(presets.map { ($0 * 10).rounded() / 10 })).sorted().filter { $0 <= maxZoom + 0.01 }
        caps.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        return caps
    }

    // MARK: - Running

    func start() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if !self.session.isRunning { self.session.startRunning() }
                continuation.resume()
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                if self.session.isRunning { self.session.stopRunning() }
                continuation.resume()
            }
        }
    }

    // MARK: - Controls

    /// Zoom as the user sees it (1 = main lens).
    func setDisplayZoom(_ zoom: CGFloat, animated: Bool) {
        sessionQueue.async {
            guard let device = self.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            let factor = min(max(zoom * self.zoomDisplayDivisor, device.minAvailableVideoZoomFactor),
                             min(device.maxAvailableVideoZoomFactor, 10 * self.zoomDisplayDivisor))
            if animated {
                device.ramp(toVideoZoomFactor: factor, withRate: 8)
            } else {
                if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                device.videoZoomFactor = factor
            }
            device.unlockForConfiguration()
        }
    }

    /// Focuses and meters at a point (point-of-interest coordinates).
    func focus(at point: CGPoint) {
        sessionQueue.async {
            guard let device = self.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = point
                device.exposureMode = .autoExpose
            }
            device.unlockForConfiguration()
        }
    }

    /// Returns focus and exposure to continuous (after the scene changes).
    func resetFocus() {
        sessionQueue.async {
            guard let device = self.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            let centre = CGPoint(x: 0.5, y: 0.5)
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = centre }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = centre }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
    }

    func setExposureBias(_ bias: Float) {
        sessionQueue.async {
            guard let device = self.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            device.setExposureTargetBias(min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias), completionHandler: nil)
            device.unlockForConfiguration()
        }
    }

    func setWhiteBalance(_ option: WhiteBalanceOption) {
        sessionQueue.async {
            guard let device = self.input?.device, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            guard let kelvin = option.kelvin, device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else {
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                return
            }
            let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(kelvin), tint: 0)
            var gains = device.deviceWhiteBalanceGains(for: values)
            let maxGain = device.maxWhiteBalanceGain
            gains.redGain = min(max(gains.redGain, 1), maxGain)
            gains.greenGain = min(max(gains.greenGain, 1), maxGain)
            gains.blueGain = min(max(gains.blueGain, 1), maxGain)
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        }
    }

    // MARK: - Capture

    /// Takes a photo. RAW and ProRAW give a DNG; otherwise HEIF (or JPEG).
    /// - Parameter rotationAngle: Degrees clockwise to make the photo level,
    ///   from the rotation coordinator; stored as the photo's orientation.
    func capturePhoto(format requested: PhotoFormatOption, flash: FlashOption, rotationAngle: CGFloat) async throws -> CapturedPhoto {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async {
                guard self.input != nil, self.session.isRunning else {
                    continuation.resume(throwing: CameraError.notConfigured)
                    return
                }
                guard self.inProgress.count < 2 else {
                    continuation.resume(throwing: CameraError.busy)
                    return
                }
                let (settings, fileExtension) = self.makeSettings(format: requested, flash: flash)
                if let connection = self.photoOutput.connection(with: .video) {
                    if connection.isVideoRotationAngleSupported(rotationAngle) { connection.videoRotationAngle = rotationAngle }
                    connection.automaticallyAdjustsVideoMirroring = false
                    if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
                }
                let id = settings.uniqueID
                let delegate = PhotoCaptureDelegate(wantsRAW: settings.rawPhotoPixelFormatType != 0) { [weak self] result in
                    if let service = self {
                        service.sessionQueue.async { service.inProgress[id] = nil }
                    }
                    switch result {
                    case .success(let data): continuation.resume(returning: CapturedPhoto(data: data, fileExtension: fileExtension))
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
                self.inProgress[id] = delegate
                self.photoOutput.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }

    /// Settings the current camera supports, closest to the request.
    private func makeSettings(format requested: PhotoFormatOption, flash: FlashOption) -> (AVCapturePhotoSettings, String) {
        var settings: AVCapturePhotoSettings
        var fileExtension: String
        var isBayerRAW = false

        let rawTypes = photoOutput.availableRawPhotoPixelFormatTypes
        let proRAWType = proRAWEnabled ? rawTypes.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) : nil
        let bayerType = rawTypes.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) })

        if requested == .proRAW, let type = proRAWType {
            settings = AVCapturePhotoSettings(rawPixelFormatType: type)
            fileExtension = "dng"
        } else if requested == .raw, let type = bayerType {
            settings = AVCapturePhotoSettings(rawPixelFormatType: type)
            fileExtension = "dng"
            isBayerRAW = true
        } else if requested != .jpeg, photoOutput.availablePhotoCodecTypes.contains(.hevc) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            fileExtension = "heic"
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            fileExtension = "jpg"
        }

        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        // Bayer RAW is a single unprocessed frame, so it can't use the
        // multi-frame quality modes.
        settings.photoQualityPrioritization = isBayerRAW ? .speed : .quality
        let flashMode: AVCaptureDevice.FlashMode = flash == .on ? .on : flash == .auto ? .auto : .off
        if photoOutput.supportedFlashModes.contains(flashMode) {
            settings.flashMode = flashMode
        }
        return (settings, fileExtension)
    }
}

// MARK: - Preview frames

extension PhotoCameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frameNumber &+= 1
        let number = frameNumber
        autoreleasepool {
            preview.render(CIImage(cvPixelBuffer: pixelBuffer), grader: grader, frameNumber: number)
        }
    }
}

// MARK: - Capture delegate

/// Collects one capture's file data. Kept alive by the service until done.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let wantsRAW: Bool
    private let completion: (Result<Data, Error>) -> Void
    private var data: Data?
    private var error: Error?

    init(wantsRAW: Bool, completion: @escaping (Result<Data, Error>) -> Void) {
        self.wantsRAW = wantsRAW
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            self.error = error
            return
        }
        // With RAW only the RAW frame is delivered; keep the matching one.
        if photo.isRawPhoto == wantsRAW || data == nil {
            data = photo.fileDataRepresentation()
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let data, error == nil, self.error == nil {
            completion(.success(data))
        } else {
            let reason = (error ?? self.error)?.localizedDescription ?? "No image was produced."
            completion(.failure(PhotoCameraService.CameraError.captureFailed(reason)))
        }
    }
}
