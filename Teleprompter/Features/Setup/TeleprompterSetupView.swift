import SwiftUI
import SwiftData
import TeleprompterCore

/// Choose how to prompt a script: record video or prompter only, Auto
/// Scroll or Voice Follow, camera and quality, then start.
struct TeleprompterSetupView: View {
    @Bindable var script: Script

    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var library
    @Environment(PermissionCenter.self) private var permissions
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(LooksStore.self) private var looks
    @Environment(\.modelContext) private var modelContext

    @AppStorage("setup.sessionMode") private var sessionMode: StudioViewModel.SessionMode = .recordVideo
    @State private var studio: StudioViewModel?
    @State private var supportedFormats: [VideoResolution: [FrameRateOption]] = [:]
    @State private var hasCamera = true
    @State private var voiceProblem: String?
    @State private var speechLocales: [Locale] = []
    @State private var lockedFeature: PremiumFeature?

    private var trimmedContent: String {
        script.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            summarySection

            Section {
                Picker("Mode", selection: $sessionMode) {
                    ForEach(StudioViewModel.SessionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(sessionMode == .recordVideo
                     ? "Record yourself with the script shown on screen. The script is never part of the video."
                     : "Read your script full screen without the camera.")
            }

            scrollingSection(bindings: $preferences)

            if sessionMode == .recordVideo {
                recordingSection(bindings: $preferences)
            }

            Section {
                PrompterStylePreview(
                    settings: preferences.teleprompter,
                    sampleText: sampleText,
                    showsCameraBackdrop: sessionMode == .recordVideo
                )
                .frame(height: 190)
                .listRowInsets(EdgeInsets())

                NavigationLink {
                    PrompterStyleEditorView(showsCameraOptions: sessionMode == .recordVideo, sampleText: sampleText)
                } label: {
                    Label("Text Style", systemImage: "textformat.size")
                }
            } header: {
                Text("Appearance")
            }
        }
        .navigationTitle("Prompter")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            startButton
        }
        .task(id: preferences.recording.camera) {
            refreshCameraOptions()
        }
        .task(id: preferences.teleprompter.speechLocaleIdentifier) {
            refreshVoiceAvailability()
        }
        .onChange(of: permissions.statuses) { _, _ in
            refreshVoiceAvailability()
        }
        .fullScreenCover(item: $studio) { model in
            RecordingStudioView(model: model)
        }
        .proPaywall($lockedFeature)
    }

    // MARK: - Sections

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(script.displayTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                HStack(spacing: Theme.Spacing.m) {
                    InfoChip(systemImage: "text.word.spacing", text: "\(script.wordCount) words")
                    InfoChip(
                        systemImage: "clock",
                        text: DurationFormatting.approximate(script.estimatedDuration(wordsPerMinute: preferences.teleprompter.wordsPerMinute))
                    )
                }
                if trimmedContent.isEmpty {
                    Label("This script is empty. Add some text before prompting.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(.top, Theme.Spacing.xxs)
                }
            }
            .padding(.vertical, Theme.Spacing.xxs)
        }
    }

    private func scrollingSection(bindings: Bindable<PreferencesStore>) -> some View {
        Section {
            Picker("Scrolling", selection: scrollModeBinding) {
                ForEach(ScrollMode.allCases, id: \.self) { mode in
                    Text(optionTitle(mode.title, isLocked: !access.isAvailable(scrollMode: mode))).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if effectiveScrollMode == .automatic {
                LabeledSlider(
                    title: "Speed",
                    value: bindings.teleprompter.wordsPerMinute,
                    range: TeleprompterSettings.wordsPerMinuteRange,
                    step: 5,
                    format: { "\(Int($0)) words/min" }
                )
            } else {
                Picker("Language", selection: bindings.teleprompter.speechLocaleIdentifier) {
                    Text(SpeechRecognitionService.deviceLanguageLabel()).tag(String?.none)
                    ForEach(speechLocales, id: \.identifier) { locale in
                        Text(SpeechRecognitionService.displayName(for: locale)).tag(String?.some(locale.identifier))
                    }
                }
                voiceStatusRow
            }
        } header: {
            Text("Scrolling")
        } footer: {
            if effectiveScrollMode == .automatic {
                Text("Most people speak at 130–160 words per minute. You can change the speed while prompting.")
            } else {
                Text("Voice Follow uses speech recognition on this iPhone to move the text as you speak. Audio never leaves your device.")
            }
        }
    }

    @ViewBuilder
    private var voiceStatusRow: some View {
        if let voiceProblem {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Label("Voice Follow isn't available", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline.weight(.semibold))
                Text(voiceProblem)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if needsSettingsForVoice, let url = PermissionCenter.settingsURL {
                    Link("Open Settings", destination: url)
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(.vertical, Theme.Spacing.xxs)
        } else {
            let needsPermission = !permissions.status(.speechRecognition).isUsable || !permissions.status(.microphone).isUsable
            Label(
                needsPermission ? "You'll be asked for microphone and speech access when you start." : "Ready: speech is recognized on this iPhone.",
                systemImage: needsPermission ? "hand.raised.fill" : "checkmark.circle.fill"
            )
            .font(.footnote)
            .foregroundStyle(needsPermission ? Color.secondary : Color.green)
        }
    }

    private var needsSettingsForVoice: Bool {
        let denied: [PermissionStatus] = [.denied, .restricted]
        return denied.contains(permissions.status(.speechRecognition)) || denied.contains(permissions.status(.microphone))
    }

    // MARK: - Plan

    private var access: FeatureAccess { entitlements.access }

    /// The mode that will actually be used: Voice Follow falls back to Auto
    /// Scroll when the plan doesn't include it.
    private var effectiveScrollMode: ScrollMode {
        let mode = preferences.teleprompter.scrollMode
        return access.isAvailable(scrollMode: mode) ? mode : .automatic
    }

    private func optionTitle(_ title: String, isLocked: Bool) -> String {
        isLocked && access.showsProBadges ? "\(title) (Pro)" : title
    }

    /// Choices outside the user's plan explain themselves instead of applying.
    private var scrollModeBinding: Binding<ScrollMode> {
        Binding(
            get: { effectiveScrollMode },
            set: { mode in
                guard access.isAvailable(scrollMode: mode) else {
                    lockedFeature = .voiceFollow
                    return
                }
                preferences.teleprompter.scrollMode = mode
            }
        )
    }

    private var resolutionBinding: Binding<VideoResolution> {
        Binding(
            get: { access.sanitized(preferences.recording).resolution },
            set: { value in
                guard access.isAvailable(resolution: value) else {
                    lockedFeature = .advancedRecording
                    return
                }
                preferences.recording.resolution = value
            }
        )
    }

    private var frameRateBinding: Binding<FrameRateOption> {
        Binding(
            get: { access.sanitized(preferences.recording).frameRate },
            set: { value in
                guard access.isAvailable(frameRate: value) else {
                    lockedFeature = .advancedRecording
                    return
                }
                preferences.recording.frameRate = value
            }
        )
    }

    private func recordingSection(bindings: Bindable<PreferencesStore>) -> some View {
        Section {
            Picker("Camera", selection: bindings.recording.camera) {
                ForEach(CameraPositionOption.allCases, id: \.self) { position in
                    Text(position.title).tag(position)
                }
            }
            .pickerStyle(.segmented)

            Picker("Resolution", selection: resolutionBinding) {
                ForEach(VideoResolution.allCases, id: \.self) { resolution in
                    Text(optionTitle(resolution.title, isLocked: !access.isAvailable(resolution: resolution))).tag(resolution)
                }
            }
            Picker("Frame Rate", selection: frameRateBinding) {
                ForEach(FrameRateOption.allCases, id: \.self) { rate in
                    Text(optionTitle(rate.title, isLocked: !access.isAvailable(frameRate: rate))).tag(rate)
                }
            }
            Picker("Countdown", selection: bindings.teleprompter.countdown) {
                ForEach(CountdownOption.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
        } header: {
            Text("Recording")
        } footer: {
            Text(recordingFootnote)
        }
    }

    private var recordingFootnote: String {
        guard hasCamera else {
            return "No camera is available on this device. Choose Prompter Only to read your script."
        }
        let settings = access.sanitized(preferences.recording)
        let position = settings.camera.title.lowercased()
        guard let best = effectiveFormat() else {
            return "The \(position) camera doesn't report any supported formats."
        }
        let requested = "\(settings.resolution.title) at \(settings.frameRate.title)"
        if best.resolution != settings.resolution || best.frameRate != settings.frameRate {
            return "\(requested) isn't available on the \(position) camera, so it will record in \(best.resolution.title) at \(best.frameRate.title)."
        }
        return "Videos are saved in the app and \(settings.saveToPhotosAutomatically ? "to your photo library" : "can be saved to Photos later")."
    }

    /// The best supported combination at or below the requested one.
    private func effectiveFormat() -> (resolution: VideoResolution, frameRate: FrameRateOption)? {
        let settings = access.sanitized(preferences.recording)
        let resolutions = VideoResolution.allCases.filter { $0 <= settings.resolution }.sorted(by: >)
        for resolution in resolutions {
            let rates = supportedFormats[resolution] ?? []
            if rates.contains(settings.frameRate) { return (resolution, settings.frameRate) }
            if rates.contains(.fps30) { return (resolution, .fps30) }
        }
        return nil
    }

    // MARK: - Start

    private var startButton: some View {
        VStack(spacing: 0) {
            Button {
                start()
            } label: {
                Label(
                    sessionMode == .recordVideo ? "Open Camera" : "Start Prompter",
                    systemImage: sessionMode == .recordVideo ? "video.fill" : "play.fill"
                )
            }
            .buttonStyle(PrimaryButtonStyle(tint: sessionMode == .recordVideo ? Theme.recordRed : .accentColor))
            .disabled(trimmedContent.isEmpty)
            .opacity(trimmedContent.isEmpty ? 0.5 : 1)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(.bar)
    }

    private func start() {
        guard !trimmedContent.isEmpty else { return }
        script.lastPromptedAt = .now
        try? modelContext.save()
        studio = StudioViewModel(
            text: script.content,
            scriptTitle: script.displayTitle,
            mode: sessionMode,
            preferences: preferences,
            library: library,
            permissions: permissions,
            entitlements: entitlements,
            looks: looks
        )
    }

    // MARK: - Helpers

    private var sampleText: String {
        let words = trimmedContent.split(whereSeparator: \.isWhitespace).prefix(40)
        return words.isEmpty ? "Your script will appear here." : words.joined(separator: " ")
    }

    private func refreshCameraOptions() {
        let position = preferences.recording.camera
        hasCamera = !CameraService.devices(for: position).isEmpty || !CameraService.devices(for: position.toggled).isEmpty
        supportedFormats = CameraService.supportedOptions(for: position)
    }

    private func refreshVoiceAvailability() {
        if speechLocales.isEmpty {
            speechLocales = SpeechRecognitionService.onDeviceLocales()
        }
        let identifier = preferences.teleprompter.speechLocaleIdentifier
        if let problem = SpeechRecognitionService.availabilityProblem(localeIdentifier: identifier) {
            voiceProblem = problem.localizedDescription
        } else if permissions.status(.speechRecognition) == .denied || permissions.status(.speechRecognition) == .restricted {
            voiceProblem = "Speech Recognition permission is off. Allow it in Settings to use Voice Follow."
        } else if permissions.status(.microphone) == .denied || permissions.status(.microphone) == .restricted {
            voiceProblem = "Microphone permission is off. Allow it in Settings to use Voice Follow."
        } else {
            voiceProblem = nil
        }
    }
}

/// Full text-style editor with a live preview pinned at the top.
struct PrompterStyleEditorView: View {
    var showsCameraOptions = true
    var sampleText = "Good morning, everyone. Thank you for being here today. I'd like to share three ideas with you."

    @Environment(PreferencesStore.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            PrompterStyleControls(settings: $preferences.teleprompter, showsCameraOptions: showsCameraOptions)
            Section {
                Button("Reset Text Style", role: .destructive) {
                    preferences.resetTeleprompterStyle()
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PrompterStylePreview(
                settings: preferences.teleprompter,
                sampleText: sampleText,
                showsCameraBackdrop: showsCameraOptions
            )
            .frame(height: 170)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(.bar)
        }
        .navigationTitle("Text Style")
        .navigationBarTitleDisplayMode(.inline)
    }
}
