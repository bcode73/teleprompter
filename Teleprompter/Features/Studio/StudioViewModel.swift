import AVFoundation
import Observation
import SwiftUI
import UIKit
import TeleprompterCore

/// Coordinates one prompting session: the camera, the recording, the
/// teleprompter and Voice Follow.
///
/// The teleprompter is a SwiftUI/UIKit overlay drawn on screen only. Video
/// frames go straight from the camera to the file writer, so the script can
/// never appear in a recording.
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

    let rotation = CaptureRotationTracker()
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let library: RecordingLibrary
    @ObservationIgnored private let permissions: PermissionCenter
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isShutDown = false
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var recordingAngle: CGFloat = 90
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(
        text: String,
        scriptTitle: String,
        mode: SessionMode,
        preferences: PreferencesStore,
        library: RecordingLibrary,
        permissions: PermissionCenter
    ) {
        let settings = preferences.teleprompter
        self.mode = mode
        self.scriptTitle = scriptTitle
        self.preferences = preferences
        self.library = library
        self.permissions = permissions
        let prompter = PrompterController(text: text, mode: settings.scrollMode, wordsPerMinute: settings.wordsPerMinute)
        self.prompter = prompter
        self.voice = VoiceFollowController(text: text, tokenIndex: prompter.tokenIndex)
        self.camera = mode == .recordVideo ? CameraService() : nil
        self.cameraPosition = preferences.recording.camera
        self.scrollMode = settings.scrollMode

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
            Task { @MainActor in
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
        isShutDown = true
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

    private func configureCamera(includeAudio: Bool) async {
        guard let camera else { return }
        let recording = preferences.recording
        let configuration = CameraService.Configuration(
            position: cameraPosition,
            resolution: recording.resolution,
            frameRate: recording.frameRate,
            codec: recording.codec,
            stabilization: recording.stabilization
        )
        do {
            let format = try await camera.configure(configuration, includeAudio: includeAudio)
            activeFormat = format
            isTorchOn = false
            rotation.update(device: format.device)
            await camera.start()
            cameraState = .running
            if format.isFallback {
                let requested = "\(recording.resolution.title) at \(recording.frameRate.title)"
                showNotice(.info, "\(requested) isn't available on the \(cameraPosition.title.lowercased()) camera. Recording in \(format.summary).")
            }
        } catch {
            activeFormat = nil
            cameraState = .failed(error.localizedDescription)
        }
    }

    /// Called once the preview layer exists, so the rotation tracker can
    /// keep it level.
    func previewLayerReady(_ layer: AVCaptureVideoPreviewLayer) {
        rotation.setPreviewLayer(layer)
        if let device = activeFormat?.device {
            rotation.update(device: device)
        }
    }

    func switchCamera() async {
        guard camera != nil, !isRecording, !isCountingDown, !isSwitchingCamera, cameraState == .running else { return }
        let newPosition = cameraPosition.toggled
        guard CameraService.device(for: newPosition) != nil else {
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
        guard canRecord else { return }
        if let free = RecordingLibrary.availableCapacity(), free < Self.minimumFreeSpace {
            showNotice(.error, "There isn't enough storage to record. Free up at least 500 MB and try again.")
            return
        }
        prompter.pause()
        let seconds = preferences.teleprompter.countdown.seconds
        guard seconds > 0 else {
            Task { await startRecording() }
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
            await self?.startRecording()
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        if isCountingDown {
            recordingState = .idle
        }
    }

    private func startRecording() async {
        countdownTask = nil
        guard let camera, canRecord else {
            recordingState = .idle
            return
        }
        let url = library.makeTemporaryRecordingURL()
        let angle = rotation.captureAngle
        do {
            try await camera.startRecording(to: url, rotationAngle: angle, codec: preferences.recording.codec)
        } catch {
            recordingState = .idle
            showNotice(.error, error.localizedDescription)
            return
        }
        recordingAngle = angle
        elapsed = 0
        recordingState = .recording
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
            scriptTitle: scriptTitle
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
            showNotice(.success, "Saved to Videos", recordingID: item.id)
            return
        }
        do {
            try await library.saveToPhotos(item)
            lastRecording = library.item(withID: item.id) ?? item
            showNotice(.success, "Saved to Photos and Videos", recordingID: item.id)
        } catch {
            showNotice(.warning, "Saved to Videos, but not to Photos: \(error.localizedDescription)", recordingID: item.id)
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
        guard newMode != scrollMode else { return }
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
