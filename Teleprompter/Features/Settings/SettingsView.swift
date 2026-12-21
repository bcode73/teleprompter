import SwiftUI
import TeleprompterCore

/// App-wide defaults, permissions, storage and privacy information.
struct SettingsView: View {
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var library
    @Environment(PhotoLibrary.self) private var photos
    @Environment(PermissionCenter.self) private var permissions
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(PurchaseStore.self) private var purchases

    @State private var supportedFormats: [VideoResolution: [FrameRateOption]] = [:]
    @State private var speechLocales: [Locale] = []
    @State private var freeSpace: Int64?
    @State private var lockedFeature: PremiumFeature?
    @State private var showsPaywall = false

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            if entitlements.offersPro {
                Section {
                    Button {
                        showsPaywall = true
                    } label: {
                        ProRow(ownedPlan: purchases.ownedPlan)
                    }
                    .buttonStyle(.plain)
                }
            }

            Section {
                Picker("Default Camera", selection: $preferences.recording.camera) {
                    ForEach(CameraPositionOption.allCases, id: \.self) { position in
                        Text(position.title).tag(position)
                    }
                }
                Picker("Resolution", selection: resolutionBinding) {
                    ForEach(resolutionOptions, id: \.self) { resolution in
                        Text(optionTitle(resolution.title, isLocked: !access.isAvailable(resolution: resolution))).tag(resolution)
                    }
                }
                Picker("Frame Rate", selection: frameRateBinding) {
                    ForEach(frameRateOptions, id: \.self) { rate in
                        Text(optionTitle(rate.title, isLocked: !access.isAvailable(frameRate: rate))).tag(rate)
                    }
                }
                Picker("Format", selection: $preferences.recording.codec) {
                    ForEach(VideoCodecOption.allCases, id: \.self) { codec in
                        Text(codec.title).tag(codec)
                    }
                }
                Toggle("Video Stabilization", isOn: $preferences.recording.stabilization)
                Toggle("Save to Photos Automatically", isOn: $preferences.recording.saveToPhotosAutomatically)
                Picker("Countdown", selection: $preferences.teleprompter.countdown) {
                    ForEach(CountdownOption.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
            } header: {
                Text("Recording")
            } footer: {
                Text(recordingFootnote)
            }

            Section {
                Picker("Default Scrolling", selection: scrollModeBinding) {
                    ForEach(ScrollMode.allCases, id: \.self) { mode in
                        Text(optionTitle(mode.title, isLocked: !access.isAvailable(scrollMode: mode))).tag(mode)
                    }
                }
                LabeledSlider(
                    title: "Default Speed",
                    value: $preferences.teleprompter.wordsPerMinute,
                    range: TeleprompterSettings.wordsPerMinuteRange,
                    step: 5,
                    format: { "\(Int($0)) words/min" }
                )
                NavigationLink {
                    PrompterStyleEditorView()
                } label: {
                    Label("Text Style", systemImage: "textformat.size")
                }
            } header: {
                Text("Prompter")
            }

            Section {
                Picker("Language", selection: $preferences.teleprompter.speechLocaleIdentifier) {
                    Text("Device Language").tag(String?.none)
                    ForEach(speechLocales, id: \.identifier) { locale in
                        Text(SpeechRecognitionService.displayName(for: locale)).tag(String?.some(locale.identifier))
                    }
                }
            } header: {
                Text("Voice Follow")
            } footer: {
                if speechLocales.isEmpty {
                    Text("On-device speech recognition isn't available on this iPhone, so Voice Follow can't be used. Auto Scroll works everywhere.")
                } else {
                    Text("Only languages recognized entirely on this iPhone are listed. Your voice is never sent anywhere.")
                }
            }

            Section("Appearance") {
                Picker("Theme", selection: $preferences.preferences.appearance) {
                    ForEach(AppearancePreference.allCases, id: \.self) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                ForEach(PermissionKind.allCases) { kind in
                    PermissionRow(kind: kind, status: permissions.status(kind)) {
                        Task { _ = await permissions.request(kind) }
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("Permissions are only requested when a feature needs them.")
            }

            Section {
                NavigationLink {
                    StorageView(showsDoneButton: false)
                } label: {
                    LabeledContent("Photos & Videos", value: DurationFormatting.fileSize(photos.totalSize + library.totalSize))
                }
                if let freeSpace {
                    LabeledContent("Available on This Device", value: DurationFormatting.fileSize(freeSpace))
                }
            } header: {
                Text("Storage")
            } footer: {
                Text("Photos and videos saved to Photos stay in your photo library if you delete them here.")
            }

            Section {
                Label("Everything stays on this device", systemImage: "lock.shield.fill")
                Text("Scripts, photos, videos and looks are stored only on your device. There's no account, no tracking and no analytics, and nothing is uploaded. Voice Follow uses on-device speech recognition.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Privacy")
            }

            Section {
                LabeledContent("Version", value: Self.versionString)
                LabeledContent("Plan", value: planDescription)
            } header: {
                Text("About")
            }

            if entitlements.isTestBuild {
                Section {
                    Toggle("Preview Pro Launch", isOn: Binding(
                        get: { entitlements.previewsProLaunch },
                        set: { entitlements.setPreviewsProLaunch($0) }
                    ))
                } header: {
                    Text("Testing")
                } footer: {
                    Text("Test builds only. Use the app as it will be once \(Branding.proName) is on sale: Pro looks, Voice Follow, 4K and high frame rates, RAW and advanced editing are locked until you buy Pro. Purchases here use Apple's sandbox and aren't charged.")
                }
            }
        }
        .navigationTitle("Settings")
        .task {
            if speechLocales.isEmpty {
                speechLocales = SpeechRecognitionService.onDeviceLocales()
            }
            freeSpace = RecordingLibrary.availableCapacity()
            permissions.refresh()
        }
        .task(id: preferences.recording.camera) {
            supportedFormats = CameraService.supportedOptions(for: preferences.recording.camera)
        }
        .proPaywall($lockedFeature)
        .sheet(isPresented: $showsPaywall) {
            PaywallView()
        }
    }

    private var access: FeatureAccess { entitlements.access }

    /// Only what the default camera supports (plus the current choice, so
    /// the picker always shows it). Everything when there's no camera.
    private var resolutionOptions: [VideoResolution] {
        guard !supportedFormats.isEmpty else { return VideoResolution.allCases }
        let current = preferences.recording.resolution
        return VideoResolution.allCases.filter { supportedFormats[$0] != nil || $0 == current }
    }

    private var frameRateOptions: [FrameRateOption] {
        guard !supportedFormats.isEmpty else { return FrameRateOption.allCases }
        let settings = preferences.recording
        let supported = supportedFormats[settings.resolution] ?? []
        return FrameRateOption.allCases.filter { supported.contains($0) || $0 == settings.frameRate }
    }

    private func optionTitle(_ title: String, isLocked: Bool) -> String {
        isLocked && access.showsProBadges ? "\(title) (Pro)" : title
    }

    /// Choices outside the user's plan are not applied.
    private var resolutionBinding: Binding<VideoResolution> {
        Binding(
            get: { preferences.recording.resolution },
            set: { value in
                guard access.isAvailable(resolution: value) else {
                    lockedFeature = .advancedRecording
                    return
                }
                preferences.recording.resolution = value
            }
        )
    }

    private var scrollModeBinding: Binding<ScrollMode> {
        Binding(
            get: {
                let mode = preferences.teleprompter.scrollMode
                return access.isAvailable(scrollMode: mode) ? mode : .automatic
            },
            set: { mode in
                guard access.isAvailable(scrollMode: mode) else {
                    lockedFeature = .voiceFollow
                    return
                }
                preferences.teleprompter.scrollMode = mode
            }
        )
    }

    private var frameRateBinding: Binding<FrameRateOption> {
        Binding(
            get: { preferences.recording.frameRate },
            set: { value in
                guard access.isAvailable(frameRate: value) else {
                    lockedFeature = .advancedRecording
                    return
                }
                preferences.recording.frameRate = value
            }
        )
    }

    private var recordingFootnote: String {
        let settings = preferences.recording
        let rates = supportedFormats[settings.resolution] ?? []
        if supportedFormats.isEmpty {
            return "No camera is available on this device."
        }
        if !rates.contains(settings.frameRate) {
            return "\(settings.resolution.title) at \(settings.frameRate.title) isn't supported by the \(settings.camera.title.lowercased()) camera. The closest supported setting is used automatically."
        }
        if access.showsProBadges, access.sanitized(settings) != settings {
            return "4K and 24 or 60 fps are part of Pro. Videos are recorded in \(access.sanitized(settings).resolution.title) at 30 fps."
        }
        return "Only formats the \(settings.camera.title.lowercased()) camera supports are listed. With a look applied, 4K records at up to 30 fps. HEVC files are about half the size of H.264."
    }

    private var planDescription: String {
        if let plan = purchases.ownedPlan { return "Pro (\(plan.title))" }
        if entitlements.mode == .allFeaturesFree { return "Free — every feature included" }
        return "Free"
    }

    private static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}

private struct PermissionRow: View {
    let kind: PermissionKind
    let status: PermissionStatus
    let request: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: kind.systemImage)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(kind.purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            switch status {
            case .notDetermined:
                Button("Allow", action: request)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            case .denied, .restricted:
                if let url = PermissionCenter.settingsURL {
                    Link("Settings", destination: url)
                        .font(.subheadline)
                } else {
                    Text(status.title).foregroundStyle(.secondary)
                }
            case .granted, .limited:
                Label(status.title, systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.green)
                    .accessibilityLabel(status.title)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Pro row at the top of Settings.
private struct ProRow: View {
    let ownedPlan: ProProduct?

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sparkles")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Theme.proGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(Branding.proName)
                    .font(.headline)
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private var status: String {
        switch ownedPlan {
        case .monthly: return "Active · Monthly"
        case .annual: return "Active · Yearly"
        case .lifetime: return "Active · Lifetime"
        case nil: return "Unlock every look and tool"
        }
    }
}
