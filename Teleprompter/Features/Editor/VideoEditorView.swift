import AVFoundation
import SwiftUI
import TeleprompterCore

/// Trim a recording, apply a look, adjust brightness and contrast, preview
/// the result and export it, all on the device.
///
/// Exports are saved as a new video by default, so the original is kept.
/// Replacing the original is offered only after an explicit confirmation.
struct VideoEditorView: View {
    @State private var model: VideoEditorModel
    @State private var tool: Tool = .trim
    @State private var confirmsReplace = false
    @State private var confirmsDiscard = false
    @State private var lockedFeature: PremiumFeature?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    enum Tool: String, CaseIterable, Identifiable {
        case trim
        case look
        case adjust

        var id: String { rawValue }

        var title: String {
            switch self {
            case .trim: return "Trim"
            case .look: return "Look"
            case .adjust: return "Adjust"
            }
        }
    }

    init(model: VideoEditorModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                controls
            }
            .background(Color.black)
            .navigationTitle("Edit Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { toolbar }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.hasChanges || model.exportState.isExporting)
        .task { await model.load() }
        .onDisappear { model.tearDown() }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(to: phase)
        }
        .overlay { exportOverlay }
        .confirmationDialog("Replace the original video?", isPresented: $confirmsReplace, titleVisibility: .visible) {
            Button("Replace Original", role: .destructive) {
                model.export(replacingOriginal: true)
            }
            Button("Save as New Video Instead") {
                model.export(replacingOriginal: false)
            }
        } message: {
            Text("The original recording will be overwritten with the edited version. This can't be undone. Copies already saved to Photos aren't affected.")
        }
        .confirmationDialog("Discard your edits?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard Edits", role: .destructive) { close() }
        }
        .alert(
            "Export Failed",
            isPresented: Binding(
                get: { if case .failed = model.exportState { return true } else { return false } },
                set: { if !$0 { model.dismissExportResult() } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            if case .failed(let message) = model.exportState {
                Text(message)
            }
        }
        .alert(
            "Included with Pro",
            isPresented: Binding(get: { lockedFeature != nil }, set: { if !$0 { lockedFeature = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(lockedFeature?.title ?? "This feature") is part of Teleprompter Pro.")
        }
    }

    // MARK: - Preview

    private var preview: some View {
        ZStack {
            Color.black
            if let error = model.loadError {
                ContentUnavailableView("Can't Edit This Video", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                GradedPreviewView(renderer: model.renderer, accessibilityLabel: "Video preview")
                    .overlay {
                        if model.isComparing {
                            EditorCompareLabels()
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.togglePlay() }
                if !model.isLoaded {
                    ProgressView()
                        .tint(.white)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAction(named: model.isPlaying ? "Pause" : "Play") { model.togglePlay() }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: Theme.Spacing.s) {
            playbackRow
                .padding(.horizontal, Theme.Spacing.m)
            TrimTimelineView(
                frames: model.timelineFrames,
                trim: model.trim,
                currentTime: model.currentTime,
                onStartChange: { model.setTrimStart($0) },
                onEndChange: { model.setTrimEnd($0) },
                onScrub: { model.scrub(to: $0) }
            )
            .padding(.horizontal, Theme.Spacing.m)
            .disabled(!model.isLoaded)

            Picker("Tool", selection: $tool) {
                ForEach(Tool.allCases) { tool in
                    Text(tool.title).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Theme.Spacing.m)

            toolPanel
                .frame(minHeight: 150, alignment: .top)
        }
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.xs)
        .background(.bar)
        .disabled(!model.isLoaded || model.exportState.isExporting)
    }

    private var playbackRow: some View {
        HStack(spacing: Theme.Spacing.s) {
            Button {
                model.togglePlay()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")

            Text("\(DurationFormatting.clock(model.currentTime)) / \(DurationFormatting.clock(model.duration))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            Label(DurationFormatting.clock(model.trim.duration), systemImage: "scissors")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(model.trim.isFullLength ? Color.secondary : Color.yellow)
                .accessibilityLabel("Kept length")
                .accessibilityValue(DurationFormatting.clock(model.trim.duration))
        }
    }

    @ViewBuilder
    private var toolPanel: some View {
        switch tool {
        case .trim:
            trimPanel
        case .look:
            LookPickerView(
                selection: model.look,
                onChange: { model.setLook($0) },
                thumbnailSource: { await model.thumbnailFrame() },
                isComparing: model.isComparing,
                onCompareChange: { model.setComparing($0) }
            )
        case .adjust:
            adjustPanel
        }
    }

    private var trimPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack {
                LabeledContent("Start", value: DurationFormatting.clock(model.trim.start))
                Divider().frame(height: 20)
                LabeledContent("End", value: DurationFormatting.clock(model.trim.end))
            }
            .font(.subheadline.monospacedDigit())
            Text("Drag the yellow handles to cut the beginning and end. The original recording is kept unless you choose to replace it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Reset Trim") { model.resetTrim() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(model.trim.isFullLength)
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private var adjustPanel: some View {
        let allowed = model.access.isAvailable(.advancedEditing)
        return VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            AdjustmentSlider(
                title: "Brightness",
                systemImage: "sun.max",
                value: Binding(get: { model.look.adjustments.exposure }, set: { model.setBrightness($0) })
            )
            AdjustmentSlider(
                title: "Contrast",
                systemImage: "circle.lefthalf.filled",
                value: Binding(get: { model.look.adjustments.contrast }, set: { model.setContrast($0) })
            )
            HStack {
                if model.access.showsProBadges && !allowed {
                    ProBadge()
                }
                Spacer()
                Button("Reset") {
                    model.setBrightness(0)
                    model.setContrast(0)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(model.look.adjustments.exposure == 0 && model.look.adjustments.contrast == 0)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .disabled(!allowed)
        .overlay {
            if !allowed {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { lockedFeature = .advancedEditing }
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
                if model.hasChanges {
                    confirmsDiscard = true
                } else {
                    close()
                }
            }
            .disabled(model.exportState.isExporting)
        }
        ToolbarItem(placement: .confirmationAction) {
            Menu {
                Button {
                    model.export(replacingOriginal: false)
                } label: {
                    Label("Save as New Video", systemImage: "plus.square.on.square")
                }
                Button(role: .destructive) {
                    confirmsReplace = true
                } label: {
                    Label("Replace Original…", systemImage: "arrow.triangle.2.circlepath")
                }
            } label: {
                Text("Export")
                    .fontWeight(.semibold)
            }
            .disabled(!model.isLoaded || !model.hasChanges || model.exportState.isExporting)
            .accessibilityHint(model.hasChanges ? "" : "Trim the video or choose a look first")
        }
    }

    // MARK: - Export overlay

    @ViewBuilder
    private var exportOverlay: some View {
        switch model.exportState {
        case .exporting(let progress):
            ExportProgressCard(progress: progress) {
                model.cancelExport()
            }
        case .finished(let item, let replacedOriginal):
            ExportFinishedCard(
                item: item,
                replacedOriginal: replacedOriginal,
                isSavingToPhotos: model.isSavingToPhotos,
                photosMessage: model.photosMessage,
                saveToPhotos: { Task { await model.saveExportToPhotos() } },
                done: { close() }
            )
        case .idle, .failed:
            EmptyView()
        }
    }

    private func close() {
        model.tearDown()
        dismiss()
    }
}

/// "Exporting… 42%" with a cancel button.
private struct ExportProgressCard: View {
    let progress: Double
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: Theme.Spacing.m) {
                Text("Exporting…")
                    .font(.headline)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 220)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("Keep the app open until the export finishes.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Cancel", role: .cancel, action: cancel)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Exporting, \(Int((progress * 100).rounded())) percent")
        }
    }
}

/// Shown when the export is saved.
private struct ExportFinishedCard: View {
    let item: RecordingItem
    let replacedOriginal: Bool
    let isSavingToPhotos: Bool
    let photosMessage: String?
    let saveToPhotos: () -> Void
    let done: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
                Text(replacedOriginal ? "Original Replaced" : "Saved to Videos")
                    .font(.headline)
                Text(replacedOriginal
                     ? "The recording now contains your edits."
                     : "The edited video was added to Videos. The original is unchanged.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    saveToPhotos()
                } label: {
                    HStack {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                        if isSavingToPhotos { ProgressView() }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isSavingToPhotos || item.savedToPhotos || photosMessage != nil)
                if let photosMessage {
                    Text(photosMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button("Done", action: done)
                    .buttonStyle(.borderedProminent)
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        }
    }
}

/// "Before" / "After" labels and the divider over the editor preview.
private struct EditorCompareLabels: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: proxy.size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                HStack {
                    tag("Before")
                    Spacer()
                    tag("After")
                }
                .padding(Theme.Spacing.s)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Comparing: original on the left, edited on the right")
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.5), in: Capsule())
    }
}
