import AVFoundation
import SwiftUI
import TeleprompterCore

/// The full-screen prompting and recording screen.
///
/// The camera preview fills the screen; the teleprompter sits at the top,
/// close to the front camera, so your eyes stay near the lens. Controls sit
/// at the bottom. With Clean Screen on, everything but the script leaves the
/// screen as soon as recording starts; a tap brings the controls back for a
/// few seconds. Tap to focus, the exposure strip, the grid, level and frame
/// guides are shown between takes. Nothing drawn here is part of the video.
struct RecordingStudioView: View {
    @State private var model: StudioViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var library
    @Environment(LooksStore.self) private var looks

    @AppStorage("studio.hideControlsWhileRecording") private var hidesControlsWhileRecording = true
    @State private var controlsHidden = false
    @State private var lastInteraction = Date.now
    @State private var showsSettings = false
    @State private var confirmsExit = false
    @State private var isClosing = false
    @State private var reviewItem: RecordingItem?
    @State private var showsLooks = false
    @State private var showsExposure = false
    @State private var lockedFeature: PremiumFeature?
    /// Height of the controls at the bottom, so a prompter placed at the
    /// bottom sits above them.
    @State private var controlsHeight: CGFloat = 160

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
                backdrop(isLandscape: isLandscape)
                    .ignoresSafeArea()

                if model.showsPrompter {
                    prompter(height: prompterHeight, in: proxy)
                }

                if showsCamera {
                    cameraStateOverlay
                        .padding(.top, placement == .top ? prompterHeight : 0)
                        .padding(.bottom, placement == .bottom ? prompterHeight + controlsHeight : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                countdownOverlay

                VStack(spacing: Theme.Spacing.s) {
                    Spacer(minLength: 0)
                    if !controlsHidden || model.notice?.kind == .error {
                        noticeBanner
                    }
                    voiceProblemBanner
                    if model.isRecording, !controlsHidden {
                        RecordingTimerPill(model: model)
                            .onTapGesture { revealControls() }
                    }
                    if showsLooks {
                        looksPanel
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if !controlsHidden {
                        if showsExposure, model.canAdjustExposure {
                            exposureStrip
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if showsCamera, model.cameraState == .running {
                            if model.activeFormat?.canZoom == true {
                                ZoomControl(
                                    scale: model.zoomScale,
                                    zoom: Double(model.zoomFactor),
                                    onSelect: { value in
                                        lastInteraction = .now
                                        model.setZoom(CGFloat(value), animated: true)
                                    },
                                    onDrag: { value in
                                        lastInteraction = .now
                                        model.setZoom(CGFloat(value), animated: false)
                                    }
                                )
                                .transition(.opacity)
                            }
                            captureChips
                                .transition(.opacity)
                        }
                        controlPanel
                            .background {
                                GeometryReader { geometry in
                                    Color.clear
                                        .onAppear { updateControlsHeight(geometry.size.height) }
                                        .onChange(of: geometry.size.height) { _, height in
                                            updateControlsHeight(height)
                                        }
                                }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, Theme.Spacing.xs)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: controlsHidden)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showsLooks)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showsExposure)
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
        .onChange(of: levelIsActive, initial: true) { _, active in
            model.level.setActive(active)
        }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(to: phase)
        }
        .onChange(of: looks.library) {
            // A saved look in use was edited, or a LUT it used was removed.
            model.refreshLook()
        }
        .onChange(of: preferences.teleprompter.wordsPerMinute) { _, value in
            // Keeps the prompter in step when the speed is reset from settings.
            if value != model.prompter.wordsPerMinute {
                model.prompter.setWordsPerMinute(value)
            }
        }
        .onChange(of: model.recordingState) { old, state in
            if state != .idle {
                showsLooks = false
                showsExposure = false
            }
            if state == .recording, old != .paused, hidesControlsWhileRecording {
                // A clean screen from the first frame: only the script stays.
                controlsHidden = true
            } else if state != .recording {
                controlsHidden = false
            }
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
        .proPaywall($lockedFeature)
    }

    // MARK: - Layout

    /// Keeps a bottom prompter clear of the controls and the chips above
    /// them. Not changed while recording, so the text never jumps.
    private func updateControlsHeight(_ panelHeight: CGFloat) {
        guard !model.isRecording, panelHeight > 0 else { return }
        let zoomRow: CGFloat = model.activeFormat?.canZoom == true ? 62 + Theme.Spacing.s : 0
        let chips: CGFloat = showsCamera ? 32 + Theme.Spacing.s + zoomRow : 0
        controlsHeight = panelHeight + chips + Theme.Spacing.s + Theme.Spacing.xs
    }

    /// Where the prompter sits over the camera; it fills the screen without one.
    private var placement: PrompterPlacement {
        showsCamera ? settings.placement : .top
    }

    @ViewBuilder
    private func prompter(height: CGFloat, in proxy: GeometryProxy) -> some View {
        let progress = PrompterProgressBar(prompter: model.prompter)
            .opacity(showsCamera ? 1 : 0.6)
        switch placement {
        case .top:
            // Runs under the status bar area, as close to the lens as possible.
            VStack(spacing: 0) {
                PrompterView(
                    controller: model.prompter,
                    settings: settings,
                    isOverCamera: showsCamera,
                    topInset: proxy.safeAreaInsets.top
                )
                .frame(height: height + proxy.safeAreaInsets.top)
                .overlay(alignment: .bottom) { progress }
                Spacer(minLength: 0)
            }
            .ignoresSafeArea(edges: .top)
        case .center:
            PrompterView(controller: model.prompter, settings: settings, isOverCamera: true, topInset: 0)
                .frame(height: height)
                .overlay(alignment: .bottom) { progress }
                .frame(maxHeight: .infinity, alignment: .center)
        case .bottom:
            PrompterView(controller: model.prompter, settings: settings, isOverCamera: true, topInset: 0)
                .frame(height: height)
                .overlay(alignment: .bottom) { progress }
                .padding(.bottom, controlsHeight)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func visiblePrompterHeight(in size: CGSize, isLandscape: Bool) -> CGFloat {
        guard model.showsPrompter else { return 0 }
        guard showsCamera else { return size.height }
        let fraction = isLandscape ? min(1, settings.prompterHeightFraction + 0.25) : settings.prompterHeightFraction
        return (size.height * fraction).rounded()
    }

    /// The level runs only while it's on screen.
    private var levelIsActive: Bool {
        showsCamera && model.framing.showsLevel && model.cameraState == .running && !model.isRecording
    }

    @ViewBuilder
    private func backdrop(isLandscape: Bool) -> some View {
        if let camera = model.camera {
            GeometryReader { geometry in
                GradedPreviewView(renderer: camera.preview) { layer in
                    model.previewLayerReady(layer)
                }
                .overlay {
                    framingOverlays(isLandscape: isLandscape)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture()
                        .onEnded { value in
                            previewTapped(at: value.location, size: geometry.size)
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in model.pinchChanged(by: value.magnification) }
                        .onEnded { _ in model.pinchEnded() }
                )
                .accessibilityHint(model.canFocus ? "Tap to focus. Pinch to zoom." : "")
            }
        } else {
            Color(settings.backgroundColor)
                .contentShape(Rectangle())
                .onTapGesture { revealControls() }
        }
    }

    /// Grid, frame guide, level and focus square. None of it is recorded,
    /// and all of it leaves the screen while recording.
    @ViewBuilder
    private func framingOverlays(isLandscape: Bool) -> some View {
        if model.isComparing {
            CompareDivider()
        }
        if showsCamera, !model.isRecording, model.cameraState == .running {
            let framing = model.framing
            VideoFrameGuides(
                guide: framing.frameGuide,
                showsGrid: framing.showsGrid,
                videoAspect: model.videoAspect(isLandscape: isLandscape)
            )
            if framing.showsLevel {
                LevelIndicator(level: model.level.reading)
            }
            if let mark = model.focusMark {
                FocusSquare()
                    .position(mark.location)
                    .id(mark.id)
            }
        }
    }

    private func previewTapped(at point: CGPoint, size: CGSize) {
        if model.isRecording || controlsHidden || !model.canFocus {
            revealControls()
            return
        }
        lastInteraction = .now
        model.focus(atViewPoint: point, viewSize: size)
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
                if model.showsPrompter {
                    transportButtons
                }
                mainButton
                if model.showsPrompter {
                    speedOrVoiceStatus
                }
                trailingButtons
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: Theme.Spacing.m) {
                if model.showsPrompter {
                    HStack(spacing: Theme.Spacing.s) {
                        transportButtons
                        Spacer(minLength: Theme.Spacing.xs)
                        speedOrVoiceStatus
                    }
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

            if showsCamera, !model.isRecording {
                Button {
                    lastInteraction = .now
                    showsLooks = true
                } label: {
                    Image(systemName: "camera.filters")
                }
                .buttonStyle(GlassCircleButtonStyle(diameter: 46, isActive: model.hasActiveLook))
                .disabled(!model.canChangeCaptureOptions)
                .accessibilityLabel("Looks")
                .accessibilityValue(model.lookTitle)
            }

            Button {
                showsSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(GlassCircleButtonStyle(diameter: 46))
            .accessibilityLabel(model.showsPrompter ? "Prompter settings" : "Recording settings")
        }
    }

    // MARK: - Looks, zoom and quality

    private var looksPanel: some View {
        LookPickerView(
            selection: model.look,
            onChange: { model.setLook($0) },
            thumbnailSource: { await model.previewSnapshot() },
            isComparing: model.isComparing,
            onCompareChange: { model.setComparing($0) },
            onDone: {
                model.setComparing(false)
                showsLooks = false
            }
        )
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, Theme.Spacing.s)
        .frame(maxWidth: 780)
    }

    /// Quality, exposure, framing, current look and zoom, just above the
    /// controls.
    private var captureChips: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if !model.isRecording {
                qualityMenu
                Button {
                    lastInteraction = .now
                    showsExposure.toggle()
                } label: {
                    Label(Self.exposureLabel(model.exposureBias), systemImage: "plusminus.circle")
                        .monospacedDigit()
                }
                .buttonStyle(StudioChipStyle(isActive: showsExposure || model.exposureBias != 0))
                .disabled(!model.canAdjustExposure)
                .accessibilityLabel("Exposure")
                .accessibilityValue(Self.exposureLabel(model.exposureBias))
                frameMenu
                if model.hasActiveLook {
                    Button {
                        showsLooks = true
                    } label: {
                        Label(model.lookTitle, systemImage: "camera.filters")
                            .lineLimit(1)
                    }
                    .buttonStyle(StudioChipStyle())
                    .disabled(!model.canChangeCaptureOptions)
                    .accessibilityLabel("Look: \(model.lookTitle)")
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private var frameMenu: some View {
        let framing = model.framing
        let isActive = framing.showsGrid || framing.showsLevel || framing.frameGuide != .off
        return Menu {
            Toggle(isOn: Binding(get: { framing.showsGrid }, set: { model.setShowsGrid($0) })) {
                Label("Grid", systemImage: "grid")
            }
            Toggle(isOn: Binding(get: { framing.showsLevel }, set: { model.setShowsLevel($0) })) {
                Label("Level", systemImage: "level")
            }
            Picker("Frame Guide", selection: Binding(get: { framing.frameGuide }, set: { model.setFrameGuide($0) })) {
                ForEach(VideoFrameGuide.allCases, id: \.self) { guide in
                    Text(guide.title).tag(guide)
                }
            }
            .pickerStyle(.menu)
            Text("Guides help you frame. They are never part of the video.")
        } label: {
            Label("Frame", systemImage: "viewfinder")
        }
        .menuStyle(.button)
        .buttonStyle(StudioChipStyle(isActive: isActive))
        .accessibilityLabel("Framing guides")
    }

    private var exposureStrip: some View {
        let range = model.exposureBiasRange
        let lower = Double(max(range.lowerBound, -3))
        let upper = Double(min(range.upperBound, 3))
        return HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sun.min")
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { Double(model.exposureBias) },
                    set: {
                        lastInteraction = .now
                        model.setExposureBias(Float(($0 * 10).rounded() / 10))
                    }
                ),
                in: lower...max(lower + 0.1, upper)
            )
            .tint(.yellow)
            .accessibilityLabel("Exposure")
            .accessibilityValue(Self.exposureLabel(model.exposureBias))
            Image(systemName: "sun.max.fill")
                .accessibilityHidden(true)
            Text(Self.exposureLabel(model.exposureBias))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .frame(width: 40)
            Button("Reset") {
                model.setExposureBias(0)
            }
            .font(.footnote.weight(.semibold))
            .disabled(model.exposureBias == 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, Theme.Spacing.m)
        .frame(maxWidth: 520)
    }

    private static func exposureLabel(_ bias: Float) -> String {
        let value = (bias * 10).rounded() / 10
        if value == 0 { return "±0" }
        return String(format: "%+.1f", value)
    }

    private var qualityMenu: some View {
        let recording = preferences.recording
        let access = model.access
        let resolution = model.activeFormat?.resolution ?? recording.resolution
        return Menu {
            Section("Resolution") {
                ForEach(VideoResolution.allCases.sorted(by: >), id: \.self) { option in
                    Button {
                        model.setQuality(resolution: option, frameRate: recording.frameRate)
                    } label: {
                        qualityLabel(
                            option.title,
                            isSelected: option == recording.resolution,
                            isLocked: !access.isAvailable(resolution: option) && access.showsProBadges
                        )
                    }
                    .disabled(!model.isSupported(resolution: option) || !access.isAvailable(resolution: option))
                }
            }
            Section("Frame Rate") {
                ForEach(FrameRateOption.allCases, id: \.self) { option in
                    Button {
                        model.setQuality(resolution: recording.resolution, frameRate: option)
                    } label: {
                        qualityLabel(
                            option.title,
                            isSelected: option == recording.frameRate,
                            isLocked: !access.isAvailable(frameRate: option) && access.showsProBadges
                        )
                    }
                    .disabled(!model.isSupported(frameRate: option, at: recording.resolution) || !access.isAvailable(frameRate: option))
                }
            }
            if model.hasActiveLook && recording.resolution == .uhd4K {
                Text("With a look, 4K records at up to 30 fps.")
            }
        } label: {
            Text("\(resolution.shortTitle) · \(model.activeFormat?.frameRate ?? recording.frameRate.rawValue)")
                .monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(StudioChipStyle())
        .disabled(!model.canChangeCaptureOptions)
        .accessibilityLabel("Recording quality")
        .accessibilityValue(model.activeFormat?.summary ?? "")
    }

    @ViewBuilder
    private func qualityLabel(_ title: String, isSelected: Bool, isLocked: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else if isLocked {
            Label(title + " (Pro)", systemImage: "lock.fill")
        } else {
            Text(title)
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
                set: { mode in
                    guard model.access.isAvailable(scrollMode: mode) else {
                        lockedFeature = .voiceFollow
                        return
                    }
                    Task { await model.setScrollMode(mode) }
                }
            )) {
                ForEach(ScrollMode.allCases, id: \.self) { mode in
                    Label(model.scrollModeTitle(mode), systemImage: mode.systemImage).tag(mode)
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
            isSheetOpen: showsSettings || confirmsExit || showsLooks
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
