import AVFoundation
import CoreMotion
import Observation
import SwiftUI
import TeleprompterCore

/// Runs the photo camera screen: the camera, its controls and settings,
/// the live look, the level, the self-timer and taking photos.
///
/// Photos are stored in the app's library as untouched originals with the
/// look and frame shape kept as edits, so both can be changed later. When
/// "Save to Photos" is on, a finished copy (look and crop applied) is also
/// added to the Photos library.
@MainActor
@Observable
final class PhotoCameraModel {

    enum CameraState: Equatable {
        case notStarted
        case starting
        case running
        case permissionDenied
        case interrupted(String)
        case failed(String)
    }

    struct Notice: Equatable {
        enum Kind { case info, warning, error }
        let kind: Kind
        let message: String
    }

    /// Where the user tapped to focus, in the preview's coordinates.
    struct FocusMark: Equatable {
        let location: CGPoint
        let id = UUID()
    }

    /// The level indicator, as drawn on screen.
    typealias LevelReading = CameraLevelReading

    let camera = PhotoCameraService()

    private(set) var cameraState: CameraState = .notStarted
    private(set) var capabilities = PhotoCameraService.Capabilities()
    private(set) var isReconfiguring = false
    private(set) var look: LookSelection
    private(set) var isComparing = false
    private(set) var zoom: CGFloat = 1
    private(set) var exposureBias: Float = 0
    private(set) var focusMark: FocusMark?
    private(set) var countdown: Int?
    private(set) var capturesInFlight = 0
    /// Goes up with every press of the shutter (drives the flash and haptic).
    private(set) var shutterCount = 0
    private(set) var lastPhoto: PhotoItem?
    private(set) var lastThumbnail: UIImage?
    private(set) var notice: Notice?
    private(set) var level: LevelReading?

    private let preferences: PreferencesStore
    private let library: PhotoLibrary
    private let permissions: PermissionCenter
    private let entitlements: EntitlementStore
    private let looks: LooksStore

    @ObservationIgnored private let rotation = CaptureRotationTracker()
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var pinchStartZoom: CGFloat?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var focusTask: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isShutDown = false
    @ObservationIgnored private var hasWarnedAboutPhotos = false
    /// The camera supports ProRAW (remembered while ProRAW is off, since
    /// turning it on changes what the camera reports).
    @ObservationIgnored private var supportsProRAW = false
    /// Debug builds only: the still picture shown instead of the camera.
    @ObservationIgnored private var screenshotFeed: Task<Void, Never>?

    init(preferences: PreferencesStore, library: PhotoLibrary, permissions: PermissionCenter, entitlements: EntitlementStore, looks: LooksStore) {
        self.preferences = preferences
        self.library = library
        self.permissions = permissions
        self.entitlements = entitlements
        self.looks = looks
        let access = entitlements.access
        look = access.sanitized(looks.library.validated(preferences.preferences.photo.look))
        lastPhoto = library.items.first

        camera.onEvent = { @Sendable [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
    }

    var access: FeatureAccess { entitlements.access }
    var settings: PhotoSettings { preferences.preferences.photo }

    // MARK: - Lifecycle

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        UIApplication.shared.isIdleTimerDisabled = true
        camera.grader.update(looks.resolve(look))
        camera.preview.setContentMode(.fit)
        updateMotion()
        if let lastPhoto {
            await loadThumbnail(for: lastPhoto)
        }
        await startCamera()
    }

    func shutdown() async {
        guard !isShutDown else { return }
        isShutDown = true
        screenshotFeed?.cancel()
        cancelCountdown()
        motion.stopDeviceMotionUpdates()
        await camera.stop()
        noticeTask?.cancel()
        focusTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            cancelCountdown()
        case .active:
            if cameraState == .permissionDenied, PermissionCenter.currentStatus(.camera).isUsable {
                Task { await startCamera() }
            } else if cameraState == .running, !camera.session.isRunning {
                Task { await camera.start() }
            }
        default:
            break
        }
    }

    func retryCamera() async {
        guard cameraState != .starting else { return }
        await startCamera()
    }

    /// Called once the preview view exists, so the preview and photos
    /// follow the way the phone is held.
    func previewLayerReady(_ layer: CALayer) {
        rotation.setPreview(layer: layer, renderer: camera.preview)
        if let device = capabilities.device {
            rotation.update(device: device)
        }
    }

    private func startCamera() async {
        #if DEBUG
        if let still = ScreenshotCameraFeed.image {
            startScreenshotFeed(still)
            return
        }
        #endif
        cameraState = .starting
        let status = await permissions.request(.camera)
        guard status.isUsable else {
            cameraState = .permissionDenied
            return
        }
        await configureCamera()
    }

    #if DEBUG
    /// Shows a still picture as if a recent iPhone Pro's camera were
    /// running (store screenshots in the simulator).
    private func startScreenshotFeed(_ still: CIImage) {
        var caps = PhotoCameraService.Capabilities()
        caps.formats = [.heif, .jpeg, .raw, .proRAW]
        caps.flashModes = [.off, .auto, .on]
        caps.supportsCustomWhiteBalance = true
        caps.supportsFocusPoint = true
        caps.supportsExposurePoint = true
        caps.exposureBiasRange = -2...2
        caps.zoomScale = .camera(deviceMinimum: 1, deviceMaximum: 135, lensSwitchOvers: [2, 10], startsAtUltraWide: true)
        caps.maxPhotoDimensions = CMVideoDimensions(width: 8064, height: 6048)
        capabilities = caps
        supportsProRAW = true
        zoom = CGFloat(caps.zoomScale.clamped(1))
        cameraState = .running
        screenshotFeed?.cancel()
        screenshotFeed = ScreenshotCameraFeed.start(still, preview: camera.preview, grader: camera.grader)
    }
    #endif

    /// Sets the camera up for the current side and format.
    private func configureCamera() async {
        guard !isShutDown else { return }
        let position = settings.camera
        let format = allowedFormat
        isReconfiguring = true
        defer { isReconfiguring = false }
        if cameraState != .running {
            cameraState = .starting
        }
        focusMark = nil
        do {
            let caps = try await camera.configure(
                position: position,
                wantsProRAW: format == .proRAW,
                singleLens: format == .raw && position == .back
            )
            capabilities = caps
            if caps.formats.contains(.proRAW) { supportsProRAW = true }
            camera.preview.setMirrored(position == .front)
            rotation.update(device: caps.device)
            zoom = CGFloat(caps.zoomScale.clamped(1))
            exposureBias = 0
            camera.setWhiteBalance(caps.supportsCustomWhiteBalance ? settings.whiteBalance : .auto)
            await camera.start()
            cameraState = .running
            if format.isRAW, !caps.formats.contains(format) {
                showNotice(.info, "\(format.title) isn't available on this camera, so photos are taken in \(effectiveFormat.title).")
            }
        } catch {
            cameraState = .failed(error.localizedDescription)
        }
    }

    private func handle(_ event: PhotoCameraService.Event) {
        switch event {
        case .interrupted(let message):
            cancelCountdown()
            if cameraState == .running { cameraState = .interrupted(message) }
        case .interruptionEnded:
            if case .interrupted = cameraState { cameraState = .running }
        case .runtimeError(let message):
            cancelCountdown()
            cameraState = .failed(message)
        case .subjectAreaChanged:
            // The camera went back to continuous focus.
            focusMark = nil
        }
    }

    // MARK: - Settings

    private func updateSettings(_ change: (inout PhotoSettings) -> Void) {
        var photo = preferences.preferences.photo
        change(&photo)
        preferences.preferences.photo = photo
    }

    func switchCamera() async {
        guard canChangeCamera else { return }
        updateSettings { $0.camera = $0.camera == .back ? .front : .back }
        setComparing(false)
        await configureCamera()
    }

    var canChangeCamera: Bool {
        cameraState == .running && !isReconfiguring && countdown == nil && capturesInFlight == 0
    }

    /// The format the user's plan allows (RAW formats need RAW capture).
    private var allowedFormat: PhotoFormatOption {
        settings.format.isRAW && !access.isAvailable(.rawCapture) ? .heif : settings.format
    }

    /// The format photos are actually taken in with this camera.
    var effectiveFormat: PhotoFormatOption {
        let wanted = allowedFormat
        if capabilities.formats.contains(wanted) { return wanted }
        return capabilities.formats.contains(.heif) ? .heif : .jpeg
    }

    /// Formats to offer for this camera. RAW needs the main lens alone, so
    /// it is offered on the back camera and checked when chosen.
    var offeredFormats: [PhotoFormatOption] {
        var formats: [PhotoFormatOption] = []
        if capabilities.formats.contains(.heif) { formats.append(.heif) }
        formats.append(.jpeg)
        if capabilities.position == .back { formats.append(.raw) }
        if supportsProRAW || capabilities.formats.contains(.proRAW) { formats.append(.proRAW) }
        return formats
    }

    /// Chooses the capture format. Returns the feature to unlock if the
    /// user's plan doesn't include it.
    func setFormat(_ format: PhotoFormatOption) async -> PremiumFeature? {
        if format.isRAW, !access.isAvailable(.rawCapture) { return .rawCapture }
        guard format != settings.format else { return nil }
        let previous = allowedFormat
        updateSettings { $0.format = format }
        // ProRAW and RAW each need the camera set up differently.
        let needsSetup = (previous == .proRAW) != (format == .proRAW) || (previous == .raw) != (format == .raw)
        if needsSetup, settings.camera == .back {
            await configureCamera()
        }
        return nil
    }

    var availableFlashModes: [FlashOption] {
        FlashOption.allCases.filter { capabilities.flashModes.contains($0) }
    }

    /// The flash mode in use (off where the camera has no flash).
    var effectiveFlash: FlashOption {
        capabilities.flashModes.contains(settings.flash) ? settings.flash : .off
    }

    func setFlash(_ flash: FlashOption) {
        updateSettings { $0.flash = flash }
    }

    func setTimer(_ timer: PhotoTimerOption) {
        updateSettings { $0.timer = timer }
    }

    func setAspect(_ aspect: CameraAspect) {
        updateSettings { $0.aspect = aspect }
    }

    func setWhiteBalance(_ option: WhiteBalanceOption) {
        guard capabilities.supportsCustomWhiteBalance || option == .auto else { return }
        updateSettings { $0.whiteBalance = option }
        camera.setWhiteBalance(option)
    }

    func setShowsGrid(_ shows: Bool) {
        updateSettings { $0.showsGrid = shows }
    }

    func setShowsLevel(_ shows: Bool) {
        updateSettings { $0.showsLevel = shows }
        updateMotion()
    }

    func setSavesToPhotos(_ saves: Bool) {
        updateSettings { $0.saveToPhotosAutomatically = saves }
    }

    // MARK: - Looks

    var hasActiveLook: Bool { looks.resolve(look) != nil }
    var lookTitle: String { looks.title(for: look) }

    func setLook(_ selection: LookSelection) {
        let allowed = access.sanitized(looks.library.validated(selection))
        look = allowed
        updateSettings { $0.look = allowed }
        camera.grader.update(looks.resolve(allowed))
        if !hasActiveLook {
            setComparing(false)
        }
    }

    /// Re-applies the look after the saved looks change.
    func refreshLook() {
        setLook(look)
    }

    func setComparing(_ comparing: Bool) {
        isComparing = comparing && hasActiveLook
        camera.preview.setCompareMode(isComparing ? .split : .off)
    }

    func previewSnapshot() async -> CGImage? {
        guard cameraState == .running else { return nil }
        return await camera.preview.requestSnapshot(maxDimension: 360)
    }

    // MARK: - Focus, exposure and zoom

    var canFocus: Bool {
        cameraState == .running && (capabilities.supportsFocusPoint || capabilities.supportsExposurePoint)
    }

    /// Focuses and meters where the preview was tapped.
    func focus(atViewPoint point: CGPoint, viewSize: CGSize) {
        guard canFocus, let sensorPoint = camera.preview.sensorPoint(forViewPoint: point, viewSize: viewSize) else { return }
        camera.focus(at: sensorPoint)
        let mark = FocusMark(location: point)
        focusMark = mark
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, self?.focusMark == mark else { return }
            self?.focusMark = nil
        }
    }

    var canAdjustExposure: Bool {
        cameraState == .running && capabilities.exposureBiasRange.upperBound > capabilities.exposureBiasRange.lowerBound
    }

    func setExposureBias(_ bias: Float) {
        let range = capabilities.exposureBiasRange
        let clamped = min(max(bias, range.lowerBound), range.upperBound)
        guard clamped != exposureBias else { return }
        exposureBias = clamped
        camera.setExposureBias(clamped)
    }

    var canZoom: Bool { capabilities.zoomScale.canZoom }

    func setZoom(_ value: CGFloat, animated: Bool) {
        let clamped = CGFloat(capabilities.zoomScale.clamped(Double(value)))
        guard abs(clamped - zoom) > 0.001 else { return }
        zoom = clamped
        camera.setDisplayZoom(clamped, animated: animated)
    }

    func pinchChanged(by magnification: CGFloat) {
        guard canZoom else { return }
        if pinchStartZoom == nil { pinchStartZoom = zoom }
        setZoom((pinchStartZoom ?? zoom) * magnification, animated: false)
    }

    func pinchEnded() {
        pinchStartZoom = nil
    }

    // MARK: - Level

    private func updateMotion() {
        guard settings.showsLevel, !isShutDown, motion.isDeviceMotionAvailable else {
            motion.stopDeviceMotionUpdates()
            level = nil
            return
        }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            MainActor.assumeIsolated {
                self?.updateLevel(DeviceLevel(gravityX: gravity.x, gravityY: gravity.y, gravityZ: gravity.z))
            }
        }
    }

    private func updateLevel(_ reading: DeviceLevel?) {
        guard let reading else {
            if level != nil { level = nil }
            return
        }
        let angle = reading.horizonAngle(interfaceRollDegrees: Self.interfaceRollDegrees)
        let reference = (angle / 90).rounded() * 90
        let new = LevelReading(horizonAngle: angle, referenceAngle: reference)
        // Small changes aren't visible; skip them to keep redraws down.
        if let level, abs(level.horizonAngle - new.horizonAngle) < 0.15, level.referenceAngle == reference { return }
        level = new
    }

    /// The roll at which the interface is upright (see `DeviceLevel`).
    private static var interfaceRollDegrees: Double {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        switch scene?.effectiveGeometry.interfaceOrientation {
        case .landscapeLeft: return 90
        case .landscapeRight: return -90
        case .portraitUpsideDown: return 180
        default: return 0
        }
    }

    // MARK: - Taking photos

    var canCapture: Bool {
        cameraState == .running && !isReconfiguring && capturesInFlight < 2
    }

    /// The shutter: takes a photo, starts the self-timer, or cancels it.
    func shutterPressed() {
        if countdown != nil {
            cancelCountdown()
            return
        }
        guard canCapture else { return }
        let seconds = settings.timer.seconds
        if seconds > 0 {
            startCountdown(seconds)
        } else {
            Task { await capture() }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        countdown = seconds
        countdownTask = Task { [weak self] in
            for remaining in stride(from: seconds, to: 0, by: -1) {
                self?.countdown = remaining
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            self?.countdown = nil
            self?.countdownTask = nil
            await self?.capture()
        }
    }

    private func capture() async {
        guard canCapture else { return }
        let format = effectiveFormat
        let flash = effectiveFlash
        let angle = rotation.captureAngle
        let selection = access.sanitized(look)
        let aspect = settings.aspect
        capturesInFlight += 1
        shutterCount += 1
        defer { capturesInFlight -= 1 }
        do {
            let photo = try await camera.capturePhoto(format: format, flash: flash, rotationAngle: angle)
            try await store(photo, look: selection, aspect: aspect)
        } catch {
            showNotice(.error, error.localizedDescription)
        }
    }

    private func store(_ photo: PhotoCameraService.CapturedPhoto, look selection: LookSelection, aspect: CameraAspect) async throws {
        let resolved = looks.resolve(selection)
        let item = try library.addPhoto(data: photo.data, fileExtension: photo.fileExtension, origin: .captured) { size in
            var recipe = PhotoEditRecipe(look: resolved == nil ? .original : selection)
            if aspect.cropsSensor {
                recipe.setAspect(aspect.cropAspect(portrait: size.height > size.width), source: size)
            }
            return recipe
        }
        if resolved != nil {
            looks.noteUsed(selection)
        }
        lastPhoto = item
        if settings.saveToPhotosAutomatically {
            enqueueSaveToPhotos(item, look: resolved)
        }
        await loadThumbnail(for: item)
    }

    /// Saves one photo at a time, so full-resolution renders never pile up.
    private func enqueueSaveToPhotos(_ item: PhotoItem, look: ResolvedLook?) {
        let previous = saveChain
        saveChain = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await PhotoExporting.saveToPhotos(item, look: look, library: library)
                if lastPhoto?.id == item.id { lastPhoto = library.item(withID: item.id) ?? lastPhoto }
            } catch PhotoLibrarySaver.SaveError.notAuthorized {
                if !hasWarnedAboutPhotos {
                    hasWarnedAboutPhotos = true
                    showNotice(.warning, "Photos are kept in the app's library. To also save them to Photos, allow access in Settings.")
                }
            } catch {
                showNotice(.warning, "The photo is in the app's library but couldn't be saved to Photos. \(error.localizedDescription)")
            }
        }
    }

    private func loadThumbnail(for item: PhotoItem) async {
        let image = await library.thumbnail(for: item, look: looks.resolve(item.recipe.look), maxPixelSize: 160)
        if lastPhoto?.id == item.id {
            lastThumbnail = image
        }
    }

    /// Picks up changes made elsewhere (the last photo edited or deleted).
    func libraryChanged() async {
        let newest = library.items.first
        guard newest != lastPhoto else { return }
        lastPhoto = newest
        lastThumbnail = nil
        if let newest {
            await loadThumbnail(for: newest)
        }
    }

    // MARK: - Notices

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    private func showNotice(_ kind: Notice.Kind, _ message: String) {
        notice = Notice(kind: kind, message: message)
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}

extension PhotoCameraModel: Identifiable {}
