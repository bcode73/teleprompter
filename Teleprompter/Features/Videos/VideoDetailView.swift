import AVKit
import SwiftUI
import TeleprompterCore

/// Plays a recording and offers Edit, Save to Photos, Share and Delete.
struct VideoDetailView: View {
    let item: RecordingItem
    /// True when shown in a sheet (from the studio) rather than pushed.
    var showsDoneButton = false

    @Environment(RecordingLibrary.self) private var library
    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(PreferencesStore.self) private var preferences
    @Environment(\.dismiss) private var dismiss

    @State private var player: AVPlayer?
    @State private var isSaving = false
    @State private var saveMessage: String?
    @State private var saveFailed = false
    @State private var confirmsDelete = false
    @State private var editor: VideoEditorModel?

    /// The latest copy of the item (for example after saving to Photos).
    private var current: RecordingItem { library.item(withID: item.id) ?? item }
    private var fileExists: Bool { FileManager.default.fileExists(atPath: library.url(for: item).path) }

    var body: some View {
        List {
            Section {
                Group {
                    if let player {
                        VideoPlayer(player: player)
                    } else if !fileExists {
                        ContentUnavailableView("Video Missing", systemImage: "exclamationmark.triangle", description: Text("The file was removed, perhaps in the Files app."))
                    } else {
                        Color.black
                    }
                }
                .aspectRatio(current.isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
                .frame(maxHeight: 520)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .listRowInsets(EdgeInsets())
            }

            Section {
                Button {
                    openEditor()
                } label: {
                    Label("Edit Video", systemImage: "slider.horizontal.below.rectangle")
                }
                .disabled(!fileExists)

                Button {
                    Task { await saveToPhotos() }
                } label: {
                    HStack {
                        Label(current.savedToPhotos ? "Save to Photos Again" : "Save to Photos", systemImage: "square.and.arrow.down")
                        Spacer()
                        if isSaving {
                            ProgressView()
                        } else if current.savedToPhotos {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .accessibilityLabel("Saved")
                        }
                    }
                }
                .disabled(isSaving || !fileExists)

                ShareLink(item: library.url(for: item)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(!fileExists)
            } footer: {
                if let saveMessage {
                    Text(saveMessage)
                        .foregroundStyle(saveFailed ? Color.red : Color.secondary)
                }
            }

            Section("Details") {
                if let title = current.scriptTitle {
                    LabeledContent("Script", value: title)
                }
                LabeledContent("Recorded") {
                    Text(current.createdAt, format: .dateTime.weekday(.wide).month().day().year().hour().minute())
                }
                LabeledContent("Duration", value: DurationFormatting.clock(current.duration))
                LabeledContent("Quality", value: current.resolutionDescription)
                LabeledContent("Size", value: DurationFormatting.fileSize(current.fileSize))
                LabeledContent("Photos", value: current.savedToPhotos ? "Saved" : "Not saved")
            }

            Section {
                Button("Delete Video", role: .destructive) {
                    confirmsDelete = true
                }
            } footer: {
                Text("Videos are kept in the app's folder, which you can also open in the Files app under On My iPhone › \(Branding.appName).")
            }
        }
        .navigationTitle(current.scriptTitle ?? "Recording")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task(id: item.id) {
            guard player == nil, fileExists else { return }
            player = AVPlayer(url: library.url(for: item))
        }
        .onDisappear {
            player?.pause()
        }
        .fullScreenCover(item: $editor, onDismiss: reloadPlayer) { model in
            VideoEditorView(model: model)
        }
        .confirmationDialog("Delete this video?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Video", role: .destructive) {
                player?.pause()
                player = nil
                library.delete(current)
                dismiss()
            }
        } message: {
            Text(current.savedToPhotos
                 ? "It will be removed from this app. The copy in your photo library is not affected."
                 : "This video hasn't been saved to Photos. Deleting it can't be undone.")
        }
    }

    private func openEditor() {
        player?.pause()
        editor = VideoEditorModel(
            item: current,
            library: library,
            looks: looks,
            entitlements: entitlements,
            preferences: preferences
        )
    }

    /// The file may have been replaced by the editor.
    private func reloadPlayer() {
        guard fileExists else {
            player = nil
            return
        }
        player = AVPlayer(url: library.url(for: item))
    }

    private func saveToPhotos() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await library.saveToPhotos(current)
            saveFailed = false
            saveMessage = "Saved to your photo library."
        } catch {
            saveFailed = true
            saveMessage = error.localizedDescription
        }
    }
}
