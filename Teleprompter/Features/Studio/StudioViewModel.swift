import AVFoundation
import Observation
import SwiftUI
import UIKit
import TeleprompterCore

/// Coordinates one prompting session: the camera, the recording, the
/// teleprompter and Voice Follow.
///
/// The teleprompter is a SwiftUI/UIKit overlay drawn on screen only. Video
/// frames go from the camera (through the selected look, if any) to the file
/// writer, so the script can never appear in a recording.
@MainActor
@Observable
final class StudioViewModel {

    enum SessionMode: String, CaseIterable, Identifiable {
        case recordVideo
        case prompterOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recordVideo: return "Record Video"
            case .prompterOnly: return "Prompter Only"
            }
        }

        var systemImage: String {
            switch self {
            case .recordVideo: return "video.fill"
            case .prompterOnly: return "text.alignleft"
            }
        }
    }

    enum CameraState: Equatable {
        case notStarted
        case starting
        case running
        case permissionDenied
        case interrupted(String)
        case failed(String)
    }

    enum RecordingState: Equatable {
        case idle
        case countingDown(Int)
        case recording
        case paused
        case finishing
    }

    /// Where the user tapped to focus, in the preview's coordinates.
    struct FocusMark: Equatable {
        let location: CGPoint
        let id = UUID()
    }

    struct Notice: Identifiable, Equatable {
        enum Kind: Equatable {
            case success
            case info
            case warning
            case error
        }

        let id = UUID()
        let kind: Kind
        let message: String
        /// A recording the notice is about, offered for review.
        var recordingID: UUID?
    }

    /// Below this much free space a recording isn't started.
    static let minimumFreeSpace: Int64 = 500 * 1024 * 1024

    let mode: SessionMode
    let scriptTitle: String
    /// False for plain video recording, without a script on screen.
    let showsPrompter: Bool
    let prompter: PrompterController
    let voice: VoiceFollowController
    /// Nil in Prompter Only mode.
    let camera: CameraService?

    private(set) var cameraState: CameraState = .notStarted
    private(set) var activeFormat: CameraService.ActiveFormat?
    private(set) var cameraPosition: CameraPositionOption
    private(set) var isTorchOn = false
    private(set) var isSwitchingCamera = false
    private(set) var recordingState: RecordingState = .idle
    /// Seconds recorded, excluding pauses.
    private(set) var elapsed: TimeInterval = 0
    private(set) var scrollMode: ScrollMode
    private(set) var notice: Notice?
    private(set) var lastRecording: RecordingItem?
    /// The colour look applied to the preview and the recording.
    private(set) var look: LookSelection
    /// Before/after split view in the preview.
    private(set) var isComparing = false
    private(set) var zoomFactor: CGFloat = 1
    /// Exposure compensation in EV.
    private(set) var exposureBias: Float = 0
    private(set) var focusMark: FocusMark?
    /// The level indicator's reading, while it's shown.
    let level = DeviceLevelMonitor()
    /// Resolutions and frame rates the current camera supports.
    private(set) var supportedFormats: [VideoResolution: [FrameRateOption]] = [:]

    var isRecording: Bool {
        switch recordingState {
        case .recording, .paused, .finishing: return true
        case .idle, .countingDown: return false
        }
    }

    var isCountingDown: Bool {
        if case .countingDown = recordingState { return true }
        return false
    }

    var canRecord: Bool { camera != nil && cameraState == .running }

    /// Looks, zoom and quality can only change between recordings.
    var canChangeCaptureOptions: Bool {
        canRecord && !isRecording && !isCountingDown && !isSwitchingCamera && pendingStart == nil
    }

    var access: FeatureAccess { entitlements.access }
    var lookTitle: String { looks.title(for: look) }

    /// A scroll mode's name, marked "(Pro)" when the plan doesn't include it.
    func scrollModeTitle(_ mode: ScrollMode) -> String {
        !access.isAvailable(scrollMode: mode) && access.showsProBadges ? "\(mode.title) (Pro)" : mode.title
    }
    var hasActiveLook: Bool { looks.resolve(look) != nil }
    var zoomScale: ZoomScale { activeFormat?.zoomScale ?? .fixed }

    let rotation = CaptureRotationTracker()
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let library: RecordingLibrary
    @ObservationIgnored private let permissions: PermissionCenter
    @ObservationIgnored private let entitlements: EntitlementStore
    @ObservationIgnored private let looks: LooksStore
    @ObservationIgnored private var pinchStartZoom: CGFloat?
    @ObservationIgnored private var focusMarkTask: Task<Void, Never>?
    /// The frame rate last asked of the camera (after the grading budget).
    @ObservationIgnored private var configuredFrameRate: FrameRateOption?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isShutDown = false
    /// Set while the camera is preparing a recording: a second tap mustn't
    /// start another, and leaving the screen meanwhile cancels it.
    private var pendingStart: UUID?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var recordingAngle: CGFloat = 90
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// Debug builds only: the still picture shown instead of the camera.
    @ObservationIgnored private var screenshotFeed: Task<Void, Never>?

    init(
        text: String,
        scriptTitle: String,
        mode: SessionMode,
        preferences: PreferencesStore,
        library: RecordingLibrary,
        permissions: PermissionCenter,
        entitlements: EntitlementStore,
        looks: LooksStore,
        showsPrompter: Bool = true
    ) {
        let settings = preferences.teleprompter
        let prompterShown = showsPrompter || mode == .prompterOnly
        self.mode = mode
        self.scriptTitle = scriptTitle
        self.showsPrompter = prompterShown
        self.preferences = preferences
        self.library = library
        self.permissions = permissions
        self.entitlements = entitlements
        self.looks = looks
        let access = entitlements.access
        // Voice Follow may not be included in the user's plan, and isn't
        // used without a script.
        let scrollMode = access.isAvailable(scrollMode: settings.scrollMode) && prompterShown ? settings.scrollMode : .automatic
        let prompter = PrompterController(text: text, mode: scrollMode, wordsPerMinute: settings.wordsPerMinute)
        self.prompter = prompter
        self.voice = VoiceFollowController(text: text, tokenIndex: prompter.tokenIndex)
        let camera = mode == .recordVideo ? CameraService() : nil
        self.camera = camera
        self.cameraPosition = preferences.recording.camera
        self.scrollMode = scrollMode
        let look = access.sanitized(looks.library.validated(preferences.preferences.look))
        self.look = look
        camera?.grader.update(looks.resolve(look))

        prompter.onPlaybackChange = { [weak self] isPlaying in
            self?.prompterPlaybackChanged(isPlaying)
        }
        prompter.onManualReposition = { [weak self] word in
            self?.voice.reposition(toWord: word)
        }
        voice.onPositionChange = { [weak self] word in
            self?.prompter.followVoice(toWord: word)
        }
        camera?.onEvent = { @Sendable [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleCameraEvent(event)
            }
        }
    }

    // MARK: - Lifecycle

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        UIApplication.shared.isIdleTimerDisabled = true
        if mode == .recordVideo {
            await startCamera()
        }
        if scrollMode == .voice {
            await startVoice()
        }
    }

    /// Stops everything; a recording in progress is finished and saved first.
    func shutdown() async {
        guard !isShutDown else { return }
        level.setActive(false)
        isShutDown = true
        screenshotFeed?.cancel()
        cancelCountdown()
        if isRecording {
            await stopRecording()
        }
        prompter.pause()
        voice.stop()
        camera?.setAudioSampleHandler(nil)
        if let camera {
            await camera.stop()
        }
        clockTask?.cancel()
        noticeTask?.cancel()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            cancelCountdown()
            prompter.pause()
            if isRecording {
                // The camera stops in the background: finish the file now so
                // nothing recorded is lost.
                beginBackgroundTask()
                Task {
                    await stopRecording()
                    endBackgroundTask()
                }
            }
        case .active:
            if cameraState == .permissionDenied, PermissionCenter.currentStatus(.camera).isUsable {
                // Access was granted in the Settings app.
                Task { await retryCamera() }
            } else if let camera, cameraState == .running, !camera.session.isRunning {
                Task { await camera.start() }
            }
        default:
            break
        }
    }

    // MARK: - Camera

    private func startCamera() async {
        guard camera != nil else { return }
        #if DEBUG
        if let still = ScreenshotCameraFeed.image, let camera {
            // Store screenshots in the simulator, which has no camera.
            cameraState = .running
            screenshotFeed?.cancel()
            screenshotFeed = ScreenshotCameraFeed.start(still, preview: camera.preview, grader: camera.grader)
            return
        }
        #endif
        cameraState = .starting
        let cameraStatus = await permissions.request(.camera)
        guard cameraStatus.isUsable else {
            cameraState = .permissionDenied
            return
        }
        let microphoneStatus = await permissions.request(.microphone)
        if !microphoneStatus.isUsable {
            showNotice(.warning, "Microphone access is off, so videos will be recorded without sound. You can allow it in Settings.")
        }
        await configureCamera(includeAudio: microphoneStatus.isUsable)
    }

    func retryCamera() async {
        guard camera != nil, !isRecording, cameraState != .starting else { return }
        // Voice Follow's audio source depends on whether the camera has a
        // microphone, so restart it afterwards.
        let restartsVoice = scrollMode == .voice
        if restartsVoice {
            voice.stop()
            camera?.setAudioSampleHandler(nil)
        }
        await startCamera()
        if restartsVoice {
            await startVoice()
        }
    }

    /// The recording settings the user's plan allows.
    private var allowedRecordingSettings: RecordingSettings {
        access.sanitized(preferences.recording)
    }

    /// The frame rate to capture at: graded 4K is limited to 30 fps.
    private func budgetedFrameRate(for settings: RecordingSettings) -> FrameRateOption {
        CaptureBudget.frameRate(requested: settings.frameRate, resolution: settings.resolution, isGrading: hasActiveLook)
    }

    private func configureCamera(includeAudio: Bool) async {
        guard let camera else { return }
        let recording = allowedRecordingSettings
        let frameRate = budgetedFrameRate(for: recording)
        let configuration = CameraService.Configuration(
            position: cameraPosition,
            resolution: recording.resolution,
            frameRate: frameRate,
            codec: recording.codec,
            stabilization: recording.stabilization
        )
        // Hold the last frame on screen while the camera changes, so the
        // old camera's frames are never shown mirrored the new way.
        camera.preview.setEnabled(false)
        do {
            let format = try await camera.configure(configuration, includeAudio: includeAudio)
            activeFormat = format
            configuredFrameRate = frameRate
            requestedResolution = recording.resolution
            isTorchOn = false
            zoomFactor = CGFloat(format.zoomScale.clamped(1))
            exposureBias = 0
            focusMark = nil
            supportedFormats = CameraService.supportedOptions(for: cameraPosition)
            rotation.update(device: format.device)
            camera.preview.setMirrored(cameraPosition == .front)
            camera.preview.setEnabled(true)
            await camera.start()
            cameraState = .running
            if format.isFallback {
                let requested = "\(recording.resolution.title) at \(frameRate.title)"
                showNotice(.info, "\(requested) isn't available on the \(cameraPosition.title.lowercased()) camera. Recording in \(format.summary).")
            } else if frameRate != recording.frameRate {
                showNotice(.info, "With a look applied, 4K records at up to 30 fps so every frame can be graded live.")
            }
        } catch {
            camera.preview.setEnabled(true)
            activeFormat = nil
            configuredFrameRate = nil
            cameraState = .failed(error.localizedDescription)
        }
    }

    /// Reconfigures the camera if the frame rate it should use has changed
    /// (a look was turned on or off at 4K, or the quality was changed).
    private func reconfigureIfNeeded() async {
        guard canChangeCaptureOptions, let format = activeFormat else { return }
        let recording = allowedRecordingSettings
        let wantedRate = budgetedFrameRate(for: recording)
        let changed = wantedRate != configuredFrameRate || recording.resolution != requestedResolution
        guard changed else { return }
        isSwitchingCamera = true
        await configureCamera(includeAudio: format.hasAudio)
        isSwitchingCamera = false
    }

    @ObservationIgnored private var requestedResolution: VideoResolution?

    /// Called once the preview view exists, so the rotation tracker can
    /// follow the interface orientation.
    func previewLayerReady(_ layer: CALayer) {
        guard let camera else { return }
        rotation.setPreview(layer: layer, renderer: camera.preview)
        if let device = activeFormat?.device {
            rotation.update(device: device)
        }
    }

    // MARK: - Looks

    /// Applies a look to the preview and to future recordings.
    func setLook(_ selection: LookSelection) {
        guard !isRecording, !isCountingDown else { return }
        let allowed = access.sanitized(looks.library.validated(selection))
        guard allowed != look else { return }
        look = allowed
        preferences.preferences.look = allowed
        let resolved = looks.resolve(allowed)
        camera?.grader.update(resolved)
        if resolved == nil {
            setComparing(false)
        }
        Task { await reconfigureIfNeeded() }
    }

    /// Re-applies the current look after the saved looks change (a custom
    /// look was edited or deleted).
    func refreshLook() {
        // The look of a recording in progress never changes.
        guard !isRecording else { return }
        let validated = access.sanitized(looks.library.validated(look))
        if validated != look {
            look = validated
            preferences.preferences.look = validated
        }
        camera?.grader.update(looks.resolve(validated))
        if !hasActiveLook {
            setComparing(false)
        }
    }

    func setComparing(_ comparing: Bool) {
        isComparing = comparing && hasActiveLook && !isRecording
        camera?.preview.setCompareMode(isComparing ? .split : .off)
    }

    /// A small frame of what the camera sees, for look thumbnails.
    func previewSnapshot() async -> CGImage? {
        guard let camera, cameraState == .running else { return nil }
        return await camera.preview.requestSnapshot(maxDimension: 360)
    }

    // MARK: - Focus, exposure and framing

    /// Tap to focus works between recordings; during a recording focus and
    /// exposure stay where they were, so the shot doesn't shift.
    var canFocus: Bool {
        guard cameraState == .running, !isRecording, !isCountingDown, let format = activeFormat else { return false }
        return format.supportsFocusPoint || format.supportsExposurePoint
    }

    var exposureBiasRange: ClosedRange<Float> { activeFormat?.exposureBiasRange ?? 0...0 }

    var canAdjustExposure: Bool {
        cameraState == .running && !isRecording && !isCountingDown && exposureBiasRange.upperBound > exposureBiasRange.lowerBound
    }

    /// Focuses and meters where the preview was tapped, and holds there.
    func focus(atViewPoint point: CGPoint, viewSize: CGSize) {
        guard canFocus, let camera, let sensorPoint = camera.preview.sensorPoint(forViewPoint: point, viewSize: viewSize) else { return }
        camera.focus(at: sensorPoint)
        let mark = FocusMark(location: point)
        focusMark = mark
        focusMarkTask?.cancel()
        focusMarkTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, self?.focusMark == mark else { return }
            self?.focusMark = nil
        }
    }

    func setExposureBias(_ bias: Float) {
        let range = exposureBiasRange
        let clamped = min(max(bias, range.lowerBound), range.upperBound)
        guard clamped != exposureBias, canAdjustExposure else { return }
        exposureBias = clamped
        camera?.setExposureBias(clamped)
    }

    var framing: RecordingSettings { preferences.recording }

    func setShowsGrid(_ shows: Bool) {
        preferences.recording.showsGrid = shows
    }

    func setShowsLevel(_ shows: Bool) {
        preferences.recording.showsLevel = shows
    }

    func setFrameGuide(_ guide: VideoFrameGuide) {
        preferences.recording.frameGuide = guide
    }

    /// The recorded video's width over height as it's shown: portrait when
    /// the screen is.
    func videoAspect(isLandscape: Bool) -> CGFloat {
        let resolution = activeFormat?.resolution ?? preferences.recording.resolution
        let long = CGFloat(max(resolution.width, resolution.height))
        let short = CGFloat(min(resolution.width, resolution.height))
        guard short > 0 else { return isLandscape ? 16 / 9 : 9 / 16 }
        return isLandscape ? long / short : short / long
    }

    // MARK: - Zoom

    func setZoom(_ factor: CGFloat, animated: Bool) {
        guard let camera, activeFormat?.canZoom == true else { return }
        let clamped = CGFloat(zoomScale.clamped(Double(factor)))
        guard abs(clamped - zoomFactor) > 0.001 else { return }
        zoomFactor = clamped
        camera.setZoom(clamped, animated: animated)
    }

    func pinchChanged(by magnification: CGFloat) {
        if pinchStartZoom == nil {
            pinchStartZoom = zoomFactor
        }
        setZoom((pinchStartZoom ?? zoomFactor) * magnification, animated: false)
    }

    func pinchEnded() {
        pinchStartZoom = nil
    }

    // MARK: - Quality

    func isSupported(resolution: VideoResolution) -> Bool {
        supportedFormats[resolution] != nil
    }

    func isSupported(frameRate: FrameRateOption, at resolution: VideoResolution) -> Bool {
        supportedFormats[resolution]?.contains(frameRate) == true
    }

    /// Changes the recording quality and restarts the camera with it.
    func setQuality(resolution: VideoResolution, frameRate: FrameRateOption) {
        guard canChangeCaptureOptions else { return }
        guard access.isAvailable(resolution: resolution), access.isAvailable(frameRate: frameRate) else { return }
        var recording = preferences.recording
        recording.resolution = resolution
        // Keep a frame rate this camera supports at the new resolution.
        if let rates = supportedFormats[resolution], !rates.contains(frameRate) {
            recording.frameRate = rates.filter { access.isAvailable(frameRate: $0) }.min { abs($0.rawValue - frameRate.rawValue) < abs($1.rawValue - frameRate.rawValue) } ?? frameRate
        } else {
            recording.frameRate = frameRate
        }
        preferences.recording = recording
        Task { await reconfigureIfNeeded() }
    }

    func switchCamera() async {
        guard camera != nil, !isRecording, !isCountingDown, !isSwitchingCamera, cameraState == .running else { return }
        let newPosition = cameraPosition.toggled
        guard !CameraService.devices(for: newPosition).isEmpty else {
            showNotice(.warning, "There's no \(newPosition.title.lowercased()) camera on this device.")
            return
        }
        isSwitchingCamera = true
        cameraPosition = newPosition
        preferences.recording.camera = newPosition
        await configureCamera(includeAudio: permissions.status(.microphone).isUsable)
        isSwitchingCamera = false
    }

    func toggleTorch() async {
        guard let camera, activeFormat?.hasTorch == true else { return }
        let wanted = !isTorchOn
        let result = await camera.setTorch(wanted)
        isTorchOn = result
        if wanted && !result {
            showNotice(.warning, "The light isn't available right now.")
        }
    }

    private func handleCameraEvent(_ event: CameraService.Event) {
        switch event {
        case .interrupted(let message):
            cancelCountdown()
            isTorchOn = false
            if isRecording {
                Task { await stopRecording() }
            }
            cameraState = .interrupted(message)
        case .interruptionEnded:
            if case .interrupted = cameraState {
                cameraState = .running
            }
        case .runtimeError(let message):
            cancelCountdown()
            if isRecording {
                Task { await stopRecording() }
            }
            cameraState = .failed(message)
        case .subjectAreaChanged:
            // The scene moved on from where focus was set: follow it again,
            // except mid-recording, where the shot must not shift.
            guard !isRecording else { return }
            camera?.resetFocus()
            focusMark = nil
        }
    }

    // MARK: - Recording

    /// The main button: start (with countdown), cancel the countdown, or stop.
    func recordButtonTapped() {
        switch recordingState {
        case .idle:
            beginRecording()
        case .countingDown:
            cancelCountdown()
        case .recording, .paused:
            Task { await stopRecording() }
        case .finishing:
            break
        }
    }

    private func beginRecording() {
        guard canRecord, pendingStart == nil else { return }
        if let free = RecordingLibrary.availableCapacity(), free < Self.minimumFreeSpace {
            showNotice(.error, "There isn't enough storage to record. Free up at least 500 MB and try again.")
            return
        }
        prompter.pause()
        let token = UUID()
        pendingStart = token
        let seconds = preferences.teleprompter.countdown.seconds
        guard seconds > 0 else {
            Task { await startRecording(token) }
            return
        }
        recordingState = .countingDown(seconds)
        countdownTask = Task { [weak self] in
            let haptics = UIImpactFeedbackGenerator(style: .light)
            for remaining in stride(from: seconds, to: 0, by: -1) {
                guard let self, !Task.isCancelled else { return }
                self.recordingState = .countingDown(remaining)
                haptics.impactOccurred()
                try? await Task.sleep(for: .seconds(1))
            }
            guard !Task.isCancelled else { return }
            await self?.startRecording(token)
        }
    }

    /// Cancels a countdown, or a recording that's still being prepared.
    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        pendingStart = nil
        if isCountingDown {
            recordingState = .idle
        }
    }

    private func startRecording(_ token: UUID) async {
        countdownTask = nil
        guard pendingStart == token, let camera, canRecord else {
            if pendingStart == token { pendingStart = nil }
            recordingState = .idle
            return
        }
        // The preview shows exactly what's recorded while recording.
        setComparing(false)
        let url = library.makeTemporaryRecordingURL()
        let angle = rotation.captureAngle
        do {
            try await camera.startRecording(to: url, rotationAngle: angle, codec: preferences.recording.codec)
        } catch {
            if pendingStart == token { pendingStart = nil }
            recordingState = .idle
            showNotice(.error, error.localizedDescription)
            return
        }
        guard pendingStart == token, !isShutDown else {
            // Cancelled while the camera was getting ready (the app left
            // the screen, or the camera was interrupted): discard the file.
            if case .success(let output) = await camera.stopRecording() {
                try? FileManager.default.removeItem(at: output.url)
            }
            recordingState = .idle
            return
        }
        pendingStart = nil
        recordingAngle = angle
        elapsed = 0
        recordingState = .recording
        looks.noteUsed(access.sanitized(look))
        startClock()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        prompter.play()
    }

    func togglePauseRecording() {
        guard let camera else { return }
        switch recordingState {
        case .recording:
            camera.pauseRecording()
            recordingState = .paused
            prompter.pause()
        case .paused:
            camera.resumeRecording()
            recordingState = .recording
            prompter.play()
        default:
            break
        }
    }

    func stopRecording() async {
        guard let camera, recordingState == .recording || recordingState == .paused else { return }
        recordingState = .finishing
        prompter.pause()
        let result = await camera.stopRecording()
        clockTask?.cancel()
        clockTask = nil
        recordingState = .idle
        switch result {
        case .success(let output):
            elapsed = output.duration
            await addToLibrary(output)
        case .failure(let error):
            showNotice(.error, error.localizedDescription)
        }
    }

    private func addToLibrary(_ output: MovieWriter.Output) async {
        let format = activeFormat
        let width = format?.resolution.width ?? 0
        let height = format?.resolution.height ?? 0
        // 90° or 270°: the landscape sensor image is shown upright (portrait).
        let quarterTurns = Int((recordingAngle / 90).rounded())
        let isPortrait = quarterTurns % 2 != 0
        let draft = RecordingLibrary.Draft(
            duration: output.duration,
            pixelWidth: isPortrait ? height : width,
            pixelHeight: isPortrait ? width : height,
            frameRate: format?.frameRate ?? 0,
            scriptTitle: showsPrompter && !scriptTitle.isEmpty ? scriptTitle : nil
        )
        let item: RecordingItem
        do {
            item = try library.addRecording(from: output.url, draft: draft)
        } catch {
            try? FileManager.default.removeItem(at: output.url)
            showNotice(.error, "The video couldn't be saved: \(error.localizedDescription)")
            return
        }
        lastRecording = item

        guard preferences.recording.saveToPhotosAutomatically else {
            showNotice(.success, "Saved to Library", recordingID: item.id)
            return
        }
        do {
            try await library.saveToPhotos(item)
            lastRecording = library.item(withID: item.id) ?? item
            showNotice(.success, "Saved to Library and Photos", recordingID: item.id)
        } catch {
            showNotice(.warning, "Saved to Library, but not to Photos: \(error.localizedDescription)", recordingID: item.id)
        }
    }

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let camera = self?.camera else { return }
                let duration = await camera.recordedDuration()
                guard !Task.isCancelled else { return }
                self?.elapsed = duration
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish recording") { [weak self] in
            MainActor.assumeIsolated {
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Scrolling and Voice Follow

    func setScrollMode(_ newMode: ScrollMode) async {
        guard newMode != scrollMode, access.isAvailable(scrollMode: newMode) else { return }
        scrollMode = newMode
        preferences.teleprompter.scrollMode = newMode
        prompter.setMode(newMode)
        if newMode == .voice {
            await startVoice()
        } else {
            voice.stop()
            camera?.setAudioSampleHandler(nil)
        }
    }

    func setWordsPerMinute(_ value: Double) {
        prompter.setWordsPerMinute(value)
        preferences.teleprompter.wordsPerMinute = prompter.wordsPerMinute
    }

    func adjustSpeed(by delta: Double) {
        setWordsPerMinute(prompter.wordsPerMinute + delta)
    }

    private func startVoice() async {
        // Use the camera's microphone when it has one, so recording and
        // recognition share a single audio input.
        let cameraHasAudio = camera != nil && cameraState == .running && activeFormat?.hasAudio == true
        if camera != nil, cameraState == .running, !cameraHasAudio {
            if permissions.status(.microphone).isUsable {
                voice.markUnavailable("The camera has no microphone input, so Voice Follow can't hear you. Use Auto Scroll, or restart the session.")
            } else {
                voice.markUnavailable("Voice Follow needs Microphone permission. You can allow it in Settings, or use Auto Scroll.")
            }
            return
        }
        if cameraHasAudio, let camera {
            let speech = voice.speech
            camera.setAudioSampleHandler { @Sendable buffer in
                speech.append(buffer)
            }
        }
        voice.reposition(toWord: prompter.readingWordIndex())
        await voice.start(
            localeIdentifier: preferences.teleprompter.speechLocaleIdentifier,
            usesCameraAudio: cameraHasAudio,
            permissions: permissions
        )
        if voice.status.isUnavailable {
            camera?.setAudioSampleHandler(nil)
        } else if !prompter.isPlaying {
            voice.pause()
        }
    }

    func retryVoice() async {
        guard scrollMode == .voice else { return }
        voice.stop()
        await startVoice()
    }

    private func prompterPlaybackChanged(_ isPlaying: Bool) {
        guard scrollMode == .voice else { return }
        if isPlaying {
            voice.reposition(toWord: prompter.readingWordIndex())
            voice.resume()
        } else {
            voice.pause()
        }
    }

    // MARK: - Notices

    func showNotice(_ kind: Notice.Kind, _ message: String, recordingID: UUID? = nil) {
        let notice = Notice(kind: kind, message: message, recordingID: recordingID)
        self.notice = notice
        noticeTask?.cancel()
        let seconds: Double = recordingID != nil ? 6 : (kind == .error ? 7 : 5)
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, self?.notice?.id == notice.id else { return }
            self?.notice = nil
        }
    }

    func dismissNotice() {
        noticeTask?.cancel()
        notice = nil
    }
}

extension StudioViewModel: Identifiable {}
