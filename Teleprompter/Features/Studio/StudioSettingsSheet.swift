import SwiftUI
import TeleprompterCore

/// Settings available while prompting or recording. Changes apply live.
struct StudioSettingsSheet: View {
    let model: StudioViewModel
    @Binding var hidesControlsWhileRecording: Bool

    @Environment(PreferencesStore.self) private var preferences
    @Environment(\.dismiss) private var dismiss
    @State private var lockedFeature: PremiumFeature?

    var body: some View {
        @Bindable var preferences = preferences
        NavigationStack {
            Form {
                if model.showsPrompter {
                    scrollingSection
                }

                if model.mode == .recordVideo {
                    Section {
                        Picker("Countdown", selection: $preferences.teleprompter.countdown) {
                            ForEach(CountdownOption.allCases, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        Toggle("Clean Screen While Recording", isOn: $hidesControlsWhileRecording)
                    } header: {
                        Text("Recording")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("While recording, only your script stays on screen. Tap the screen to show the controls.")
                            if let format = model.activeFormat {
                                Text("Recording in \(format.summary) with the \(model.cameraPosition.title.lowercased()) camera\(format.hasAudio ? "" : ", without sound"). Change quality with the button above the controls.")
                            }
                        }
                    }
                }

                if model.showsPrompter {
                    PrompterStyleControls(
                        settings: $preferences.teleprompter,
                        showsCameraOptions: model.mode == .recordVideo
                    )

                    Section {
                        Button("Reset Text Style", role: .destructive) {
                            preferences.resetTeleprompterStyle()
                        }
                    }
                }
            }
            .navigationTitle(model.showsPrompter ? "Prompter" : "Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .proPaywall($lockedFeature)
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationContentInteraction(.scrolls)
    }

    private var scrollingSection: some View {
        Section {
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
                    Text(model.scrollModeTitle(mode)).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if model.scrollMode == .automatic {
                LabeledSlider(
                    title: "Speed",
                    value: Binding(
                        get: { model.prompter.wordsPerMinute },
                        set: { model.setWordsPerMinute($0) }
                    ),
                    range: TeleprompterSettings.wordsPerMinuteRange,
                    step: 5,
                    format: { "\(Int($0)) words/min" }
                )
            } else {
                LabeledContent("Status") {
                    Text(model.voice.status.title)
                        .foregroundStyle(model.voice.status.isUnavailable ? Color.orange : Color.secondary)
                }
                if let reason = model.voice.status.unavailableReason {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Scrolling")
        } footer: {
            Text(model.scrollMode == .voice
                 ? "Voice Follow listens on this iPhone and moves the text as you speak. Nothing is sent anywhere."
                 : "Drag the text at any time to move through the script.")
        }
    }
}
