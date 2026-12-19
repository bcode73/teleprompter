import SwiftUI
import TeleprompterCore

/// App-wide defaults, permissions, storage and privacy information.
struct SettingsView: View {
    @Environment(PreferencesStore.self) private var preferences
    @Environment(RecordingLibrary.self) private var library
    @Environment(PermissionCenter.self) private var permissions
    @Environment(EntitlementStore.self) private var entitlements

    @State private var supportedFormats: [VideoResolution: [FrameRateOption]] = [:]
    @State private var speechLocales: [Locale] = []
    @State private var confirmsDeleteAll = false
    @State private var freeSpace: Int64?

    var body: some View {
        @Bindable var preferences = preferences
        Form {
            Section {
                Picker("Default Camera", selection: $preferences.recording.camera) {
                    ForEach(CameraPositionOption.allCases, id: \.self) { position in
                        Text(position.title).tag(position)
                    }
                }
                Picker("Resolution", selection: $preferences.recording.resolution) {
                    ForEach(VideoResolution.allCases, id: \.self) { resolution in
                        Text(resolution.title).tag(resolution)
                    }
                }
                Picker("Frame Rate", selection: $preferences.recording.frameRate) {
                    ForEach(FrameRateOption.allCases, id: \.self) { rate in
                        Text(rate.title).tag(rate)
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
                Picker("Default Scrolling", selection: $preferences.teleprompter.scrollMode) {
                    ForEach(ScrollMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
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
                Text("Teleprompter")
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
                LabeledContent("Videos", value: "\(library.items.count)")
                LabeledContent("Space Used", value: DurationFormatting.fileSize(library.totalSize))
                if let freeSpace {
                    LabeledContent("Available on iPhone", value: DurationFormatting.fileSize(freeSpace))
                }
                Button("Delete All Videos", role: .destructive) {
                    confirmsDeleteAll = true
                }
                .disabled(library.items.isEmpty)
            } header: {
                Text("Storage")
            } footer: {
                Text("Videos saved to Photos stay in your photo library if you delete them here.")
            }

            Section {
                Label("Everything stays on this iPhone", systemImage: "lock.shield.fill")
                Text("Scripts and videos are stored only on your device. There's no account, no tracking and no analytics, and nothing is uploaded. Voice Follow uses on-device speech recognition.")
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
        .confirmationDialog("Delete all videos?", isPresented: $confirmsDeleteAll, titleVisibility: .visible) {
            Button("Delete \(library.items.count) Videos", role: .destructive) {
                library.deleteAll()
                freeSpace = RecordingLibrary.availableCapacity()
            }
        } message: {
            Text("This removes every video from the app. Copies saved to Photos aren't affected. This can't be undone.")
        }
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
        return "HEVC files are about half the size of H.264. Choose Most Compatible for older editing apps."
    }

    private var planDescription: String {
        let access = entitlements.access
        if access.mode == .allFeaturesFree { return "Free — every feature included" }
        return access.isPro ? "Pro" : "Free"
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
