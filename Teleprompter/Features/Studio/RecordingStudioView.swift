import AVFoundation
import SwiftUI
import TeleprompterCore

/// The full-screen prompting and recording screen.
///
/// The camera preview fills the screen; the teleprompter sits at the top,
/// close to the front camera, so your eyes stay near the lens. Controls sit
/// at the bottom and fade away while recording (tap the screen to bring them
/// back). Nothing drawn here is part of the recorded video.
struct RecordingStudioView: View {
    @State private var model: StudioViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var library

    @AppStorage("studio.hideControlsWhileRecording") private var hidesControlsWhileRecording = true
    @State private var controlsHidden = false
    @State private var lastInteraction = Date.now
    @State private var showsSettings = false
    @State private var confirmsExit = false
    @State private var isClosing = false
    @State private var reviewItem: RecordingItem?

    init(model: StudioViewModel) {
        _model = State(initialValue: model)
    }

    private var settings: TeleprompterSettings { preferences.teleprompter }
    private var showsCamera: Bool { model.mode == .recordVideo }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            let prompterHeight = visiblePrompterHeight(in: proxy.size, isLandscape: isLandscape)

            ZStack(alignment: .top) {
                backdrop
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { revealControls() }

                VStack(spacing: 0) {
                    PrompterView(
                        controller: model.prompter,
                        settings: settings,
                        isOverCamera: showsCamera,
                        topInset: proxy.safeAreaInsets.top
                    )
                    .frame(height: prompterHeight + proxy.safeAreaInsets.top)
                    .overlay(alignment: .bottom) {
                        PrompterProgressBar(prompter: model.prompter)
                            .opacity(showsCamera ? 1 : 0.6)
                    }
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea(edges: .top)

                if showsCamera {
                    cameraStateOverlay
                        .padding(.top, showsCamera ? prompterHeight : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                countdownOverlay

                VStack(spacing: Theme.Spacing.s) {
                    Spacer(minLength: 0)
                    noticeBanner
                    voiceProblemBanner
                    if model.isRecording {
                        RecordingTimerPill(model: model)
                            .onTapGesture { revealControls() }
                    }
                    if !controlsHidden {
                        controlPanel
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, Theme.Spacing.xs)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: controlsHidden)
                .animation(.easeInOut(duration: 0.25), value: model.notice)
            }
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .bottom)
        .interactiveDismissDisabled(true)
        .task { await model.start() }
        .task(id: autoHideKey) { await autoHideControls() }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(to: phase)
        }
        .onChange(of: preferences.teleprompter.wordsPerMinute) { _, value in
            // Keeps the prompter in step when the speed is reset from settings.
            if value != model.prompter.wordsPerMinute {
                model.prompter.setWordsPerMinute(value)
            }
        }
        .onChange(of: model.recordingState) { _, state in
            if state != .recording { controlsHidden = false }
            lastInteraction = .now
        }
        .confirmationDialog("Stop recording?", isPresented: $confirmsExit, titleVisibility: .visible) {
            Button("Stop, Save and Exit", role: .destructive) { close() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("The video recorded so far will be saved.")
        }
        .sheet(isPresented: $showsSettings) {
            StudioSettingsSheet(model: model, hidesControlsWhileRecording: $hidesControlsWhileRecording)
        }
        .sheet(item: $reviewItem) { item in
            NavigationStack {
                VideoDetailView(item: item, showsDoneButton: true)
            }
        }
    }

    // MARK: - Layout

    private func visiblePrompterHeight(in size: CGSize, isLandscape: Bool) -> CGFloat {
        guard showsCamera else { return size.height }
        let fraction = isLandscape ? min(1, settings.prompterHeightFraction + 0.25) : settings.prompterHeightFraction
        return (size.height * fraction).rounded()
    }

    @ViewBuilder
    private var backdrop: some View {
        if let camera = model.camera {
            CameraPreviewView(session: camera.session) { layer in
                model.previewLayerReady(layer)
            }
        } else {
            Color(settings.backgroundColor)
        }
    }

    // MARK: - Overlays

    @ViewBuilder
    private var cameraStateOverlay: some View {
        switch model.cameraState {
        case .notStarted, .running:
            EmptyView()
        case .starting:
            ProgressView("Starting camera…")
                .tint(.white)
                .foregroundStyle(.white)
                .padding(Theme.Spacing.l)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        case .permissionDenied:
            StudioMessageCard(
                systemImage: "video.slash.fill",
                title: "Camera access is off",
                message: "Allow camera access in Settings to record video. You can still read your script by choosing Prompter Only.",
                actionTitle: "Open Settings"
            ) {
                if let url = PermissionCenter.settingsURL { UIApplication.shared.open(url) }
            }
        case .interrupted(let message):
            StudioMessageCard(systemImage: "pause.circle.fill", title: "Camera paused", message: message)
        case .failed(let message):
            StudioMessageCard(
                systemImage: "exclamationmark.triangle.fill",
                title: "Camera unavailable",
                message: message,
                actionTitle: "Try Again"
            ) {
                Task { await model.retryCamera() }
            }
        }
    }

    @ViewBuilder
    private var countdownOverlay: some View {
        if case .countingDown(let remaining) = model.recordingState {
            VStack(spacing: Theme.Spacing.s) {
                Text("\(remaining)")
                    .font(.system(size: 128, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: remaining)
                Text("Tap to cancel")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.25))
            .contentShape(Rectangle())
            .onTapGesture { model.cancelCountdown() }
            .ignoresSafeArea()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Recording starts in \(remaining)")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityAction { model.cancelCountdown() }
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = model.notice {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: notice.kind.systemImage)
                    .foregroundStyle(notice.kind.tint)
                Text(notice.message)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let id = notice.recordingID, let item = library.item(withID: id) {
                    Button("View") {
                        reviewItem = item
                        model.dismissNotice()
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .padding(.horizontal, Theme.Spacing.m)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .onTapGesture { model.dismissNotice() }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var voiceProblemBanner: some View {
        if model.scrollMode == .voice, let reason = model.voice.status.unavailableReason {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Label("Voice Follow isn't working", systemImage: "waveform.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Use Auto Scroll") {
                        Task { await model.setScrollMode(.automatic) }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Try Again") {
                        Task { await model.retryVoice() }
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.small)
                .buttonBorderShape(.capsule)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .padding(.horizontal, Theme.Spacing.m)
        }
    }

    // MARK: - Controls

    private var controlPanel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.m) {
                leadingButtons
                transportButtons
                mainButton
                speedOrVoiceStatus
                trailingButtons
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: Theme.Spacing.m) {
                HStack(spacing: Theme.Spacing.s) {
                    transportButtons
                    Spacer(minLength: Theme.Spacing.xs)
                    speedOrVoiceStatus
                }
                HStack {
                    leadingButtons
                    Spacer()
                    mainButton
                    Spacer()
                    trailingButtons
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, Theme.Spacing.s)
        .frame(maxWidth: 780)
        .simultaneousGesture(TapGesture().onEnded { lastInteraction = .now })
    }

    private var leadingButtons: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                if model.isRecording || model.isCountingDown {
                    confirmsExit = model.isRecording
                    if model.isCountingDown { model.cancelCountdown() }
                } else {
                    close()
                }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 46))
            .disabled(isClosing)
            .accessibilityLabel(model.isRecording ? "Stop recording and exit" : "Close")

            if showsCamera {
                if model.isRecording {
                    Button {
                        model.togglePauseRecording()
                    } label: {
                        Image(systemName: model.recordingState == .paused ? "record.circle" : "pause.fill")
                    }
                    .buttonStyle(GlassCircleButtonStyle(diameter: 46, isActive: model.recordingState == .paused))
                    .disabled(model.recordingState == .finishing)
                    .accessibilityLabel(model.recordingState == .paused ? "Resume recording" : "Pause recording")
                } else {
                    Button {
                        Task { await model.switchCamera() }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                    }
                    .buttonStyle(GlassCircleButtonStyle(diameter: 46))
                    .disabled(!model.canRecord || model.isSwitchingCamera || model.isCountingDown)
                    .accessibilityLabel("Switch camera")
                    .accessibilityValue(model.cameraPosition == .front ? "Front camera" : "Back camera")
                }
            } else {
                scrollModeMenu
            }
        }
    }

    private var trailingButtons: some View {
        HStack(spacing: Theme.Spacing.s) {
            if showsCamera {
                Button {
                    Task { await model.toggleTorch() }
                } label: {
                    Image(systemName: model.isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                }
                .buttonStyle(GlassCircleButtonStyle(diameter: 46, isActive: model.isTorchOn))
                .disabled(model.activeFormat?.hasTorch != true)
                .accessibilityLabel("Light")
                .accessibilityValue(model.isTorchOn ? "On" : "Off")
                .accessibilityHint(model.activeFormat?.hasTorch == true ? "" : "Not available on this camera")
            }

            Button {
                showsSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 46))
            .accessibilityLabel("Teleprompter settings")
        }
    }

    private var transportButtons: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button {
                model.prompter.restart()
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 38))
            .accessibilityLabel("Back to start")

            Button {
                model.prompter.rewind()
            } label: {
                Image(systemName: "backward.fill")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 38))
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel("Rewind")

            if showsCamera {
                playPauseButton(diameter: 38)
            }

            Button {
                model.prompter.fastForward()
            } label: {
                Image(systemName: "forward.fill")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 38))
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel("Fast forward")
        }
    }

    /// Record button with a camera; a large play/pause otherwise.
    @ViewBuilder
    private var mainButton: some View {
        if showsCamera {
            RecordButton(state: model.recordingState, isEnabled: model.canRecord) {
                lastInteraction = .now
                model.recordButtonTapped()
            }
        } else {
            playPauseButton(diameter: 72)
        }
    }

    private func playPauseButton(diameter: CGFloat) -> some View {
        let prompter = model.prompter
        let symbol: String
        if prompter.isPlaying {
            symbol = "pause.fill"
        } else if prompter.isAtEnd && prompter.mode == .automatic {
            symbol = "arrow.counterclockwise"
        } else {
            symbol = "play.fill"
        }
        return Button {
            prompter.togglePlayback()
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(GlassCircleButtonStyle(diameter: diameter, isActive: !prompter.isPlaying))
        .accessibilityLabel(prompter.isPlaying ? "Pause scrolling" : "Start scrolling")
    }

    @ViewBuilder
    private var speedOrVoiceStatus: some View {
        if model.scrollMode == .automatic {
            SpeedControl(wordsPerMinute: model.prompter.wordsPerMinute) { delta in
                lastInteraction = .now
                model.adjustSpeed(by: delta)
            }
        } else {
            VoiceStatusChip(voice: model.voice)
        }
    }

    private var scrollModeMenu: some View {
        Menu {
            Picker("Scrolling", selection: Binding(
                get: { model.scrollMode },
                set: { mode in Task { await model.setScrollMode(mode) } }
            )) {
                ForEach(ScrollMode.allCases, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
        } label: {
            Image(systemName: model.scrollMode.systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Scrolling mode")
        .accessibilityValue(model.scrollMode.title)
    }

    // MARK: - Behaviour

    private struct AutoHideKey: Equatable {
        var isRecording: Bool
        var enabled: Bool
        var lastInteraction: Date
        var isSheetOpen: Bool
    }

    private var autoHideKey: AutoHideKey {
        AutoHideKey(
            isRecording: model.recordingState == .recording,
            enabled: hidesControlsWhileRecording,
            lastInteraction: lastInteraction,
            isSheetOpen: showsSettings || confirmsExit
        )
    }

    private func autoHideControls() async {
        let key = autoHideKey
        guard key.isRecording, key.enabled, !key.isSheetOpen else {
            if controlsHidden { controlsHidden = false }
            return
        }
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled else { return }
        controlsHidden = true
    }

    private func revealControls() {
        lastInteraction = .now
        controlsHidden = false
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        Task {
            await model.shutdown()
            dismiss()
        }
    }
}

// MARK: - Components

/// "● 1:23" while recording; stays visible when the controls are hidden.
private struct RecordingTimerPill: View {
    let model: StudioViewModel

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if model.recordingState == .paused {
                Image(systemName: "pause.fill")
                    .font(.caption.weight(.bold))
            } else {
                Circle()
                    .fill(Theme.recordRed)
                    .frame(width: 9, height: 9)
                    .phaseAnimator([1.0, 0.35]) { dot, opacity in
                        dot.opacity(opacity)
                    } animation: { _ in .easeInOut(duration: 0.8) }
            }
            Text(DurationFormatting.clock(model.elapsed))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            if model.recordingState == .paused {
                Text("Paused")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            } else if model.recordingState == .finishing {
                Text("Saving…")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, 6)
        .background(Capsule().fill(model.recordingState == .recording ? Theme.recordRed.opacity(0.35) : Color.black.opacity(0.45)))
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(model.recordingState == .paused ? "Recording paused" : "Recording")
        .accessibilityValue(DurationFormatting.clock(model.elapsed))
        .accessibilityHint("Shows the controls")
    }
}

/// Thin progress line along the bottom of the prompter.
private struct PrompterProgressBar: View {
    let prompter: PrompterController

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.15))
            .frame(height: 3)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.accentColor)
                    .scaleEffect(x: max(0.001, prompter.progress), y: 1, anchor: .leading)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, 2)
            .accessibilityElement()
            .accessibilityLabel("Script progress")
            .accessibilityValue("\(Int(prompter.progress * 100)) percent")
    }
}

/// The red record / stop button.
private struct RecordButton: View {
    let state: StudioViewModel.RecordingState
    let isEnabled: Bool
    let action: () -> Void

    private var isActive: Bool {
        switch state {
        case .idle: return false
        case .countingDown, .recording, .paused, .finishing: return true
        }
    }

    private var label: String {
        switch state {
        case .idle: return "Start recording"
        case .countingDown: return "Cancel countdown"
        case .recording, .paused: return "Stop recording"
        case .finishing: return "Saving recording"
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 4)
                    .frame(width: 74, height: 74)
                RoundedRectangle(cornerRadius: isActive ? 8 : 30, style: .continuous)
                    .fill(Theme.recordRed)
                    .frame(width: isActive ? 30 : 60, height: isActive ? 30 : 60)
                if state == .finishing {
                    ProgressView()
                        .tint(.white)
                }
            }
            .frame(width: 78, height: 78)
            .contentShape(Circle())
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: isActive)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || state == .finishing)
        .opacity(isEnabled ? 1 : 0.4)
        .sensoryFeedback(.impact(weight: .medium), trigger: isActive)
        .accessibilityLabel(label)
    }
}

/// "− 140 WPM +" with press-and-hold repeat.
private struct SpeedControl: View {
    let wordsPerMinute: Double
    let adjust: (Double) -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button {
                adjust(-5)
            } label: {
                Image(systemName: "minus")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 34))
            .buttonRepeatBehavior(.enabled)
            .disabled(wordsPerMinute <= TeleprompterSettings.wordsPerMinuteRange.lowerBound)
            .accessibilityLabel("Slower")

            VStack(spacing: 0) {
                Text("\(Int(wordsPerMinute.rounded()))")
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("WPM")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            .frame(minWidth: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Speed")
            .accessibilityValue("\(Int(wordsPerMinute.rounded())) words per minute")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(5)
                case .decrement: adjust(-5)
                @unknown default: break
                }
            }

            Button {
                adjust(5)
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 34))
            .buttonRepeatBehavior(.enabled)
            .disabled(wordsPerMinute >= TeleprompterSettings.wordsPerMinuteRange.upperBound)
            .accessibilityLabel("Faster")
        }
    }
}

/// Shows exactly what Voice Follow is doing.
struct VoiceStatusChip: View {
    let voice: VoiceFollowController

    private var status: VoiceFollowController.Status { voice.status }
    private var recentWords: String { voice.recentWords }

    private var color: Color {
        switch status {
        case .listening: return .green
        case .starting: return .yellow
        case .paused, .off: return .gray
        case .unavailable: return .orange
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(status.title)
                    .font(.caption.weight(.semibold))
                if status == .listening, !recentWords.isEmpty {
                    Text(recentWords)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.head)
                } else if status == .paused {
                    Text("Tap play to follow")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: 170, alignment: .leading)
        .background(Color.white.opacity(0.1), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Voice Follow: \(status.title)")
    }
}

/// A message shown over the camera area.
private struct StudioMessageCard: View {
    let systemImage: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .padding(.top, Theme.Spacing.xxs)
            }
        }
        .foregroundStyle(.white)
        .padding(Theme.Spacing.l)
        .frame(maxWidth: 360)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .padding(Theme.Spacing.l)
    }
}

extension StudioViewModel.Notice.Kind {
    var systemImage: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .success: return .green
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
}

extension ScrollMode {
    var systemImage: String {
        switch self {
        case .automatic: return "arrow.down.circle"
        case .voice: return "waveform"
        }
    }
}
