import SwiftUI
import TeleprompterCore

/// What the app stores on this device, and ways to free space. Every
/// deletion is confirmed first.
struct StorageView: View {
    /// Shown in a sheet (with a Done button) or pushed from Settings.
    var showsDoneButton = true

    @Environment(\.dismiss) private var dismiss
    @Environment(PhotoLibrary.self) private var photos
    @Environment(RecordingLibrary.self) private var videos
    @Environment(LooksStore.self) private var looks

    @State private var freeSpace: Int64?
    @State private var lutSize: Int64 = 0
    @State private var pendingAction: CleanUp?
    @State private var failureMessage: String?

    enum CleanUp: Identifiable {
        case savedPhotos, savedVideos, allPhotos, allVideos
        var id: Self { self }
    }

    var body: some View {
        Form {
            Section {
                usageRow("Photos", systemImage: "photo", count: photos.items.count, size: photos.totalSize)
                usageRow("Videos", systemImage: "video", count: videos.items.count, size: videos.totalSize)
                usageRow("Imported LUTs", systemImage: "cube", count: looks.library.importedLUTs.count, size: lutSize)
                LabeledContent("Total", value: DurationFormatting.fileSize(photos.totalSize + videos.totalSize + lutSize))
                    .fontWeight(.semibold)
                if let freeSpace {
                    LabeledContent("Available on This Device", value: DurationFormatting.fileSize(freeSpace))
                }
            } header: {
                Text("On This Device")
            } footer: {
                Text("Edits are stored as small instructions next to each original, so editing never makes a second copy of a photo or video.")
            }

            Section {
                cleanUpButton(.savedPhotos, title: "Remove Photos Saved to Photos", items: savedPhotos.count, size: savedPhotos.reduce(0) { $0 + $1.fileSize })
                cleanUpButton(.savedVideos, title: "Remove Videos Saved to Photos", items: savedVideos.count, size: savedVideos.reduce(0) { $0 + $1.fileSize })
            } header: {
                Text("Free Up Space")
            } footer: {
                Text("Removes the app's copies of photos and videos you've already saved to your photo library. The copies in Photos aren't affected.")
            }

            Section {
                cleanUpButton(.allPhotos, title: "Delete All Photos", items: photos.items.count, size: photos.totalSize)
                cleanUpButton(.allVideos, title: "Delete All Videos", items: videos.items.count, size: videos.totalSize)
            }

            Section {
                Label("Nothing is uploaded", systemImage: "lock.shield.fill")
                Text("Photos, videos, scripts and looks are stored only in this app on this device. Copies leave it only when you save them to Photos or share them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { refresh() }
        .confirmationDialog(
            pendingAction.map(confirmationTitle) ?? "",
            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { action in
            Button(confirmationButton(action), role: .destructive) { perform(action) }
        } message: { action in
            Text(confirmationMessage(action))
        }
        .alert("Some items couldn't be deleted", isPresented: Binding(get: { failureMessage != nil }, set: { if !$0 { failureMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failureMessage ?? "")
        }
    }

    // MARK: - Rows

    private func usageRow(_ title: String, systemImage: String, count: Int, size: Int64) -> some View {
        LabeledContent {
            Text(DurationFormatting.fileSize(size))
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text("\(count) \(count == 1 ? "item" : "items")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: systemImage)
            }
        }
    }

    private func cleanUpButton(_ action: CleanUp, title: String, items: Int, size: Int64) -> some View {
        Button(role: .destructive) {
            pendingAction = action
        } label: {
            LabeledContent {
                if items > 0 {
                    Text("\(items) · \(DurationFormatting.fileSize(size))")
                }
            } label: {
                Text(title)
            }
        }
        .disabled(items == 0)
    }

    // MARK: - Actions

    private var savedPhotos: [PhotoItem] { photos.items.filter(\.savedToPhotos) }
    private var savedVideos: [RecordingItem] { videos.items.filter(\.savedToPhotos) }

    private func confirmationTitle(_ action: CleanUp) -> String {
        switch action {
        case .savedPhotos: return "Remove \(count(savedPhotos.count, "photo")) saved to Photos?"
        case .savedVideos: return "Remove \(count(savedVideos.count, "video")) saved to Photos?"
        case .allPhotos: return "Delete all \(count(photos.items.count, "photo"))?"
        case .allVideos: return "Delete all \(count(videos.items.count, "video"))?"
        }
    }

    private func confirmationButton(_ action: CleanUp) -> String {
        switch action {
        case .savedPhotos, .savedVideos: return "Remove from App"
        case .allPhotos: return "Delete All Photos"
        case .allVideos: return "Delete All Videos"
        }
    }

    private func confirmationMessage(_ action: CleanUp) -> String {
        switch action {
        case .savedPhotos:
            return "Their copies in your photo library stay, but their edits can no longer be changed or undone here."
        case .savedVideos:
            return "Their copies in your photo library stay."
        case .allPhotos:
            let unsaved = photos.items.count - savedPhotos.count
            return unsaved > 0
                ? "\(count(unsaved, "photo")) \(unsaved == 1 ? "hasn't" : "haven't") been saved to Photos and will be lost. This can't be undone."
                : "Copies saved to Photos aren't affected. This can't be undone."
        case .allVideos:
            let unsaved = videos.items.count - savedVideos.count
            return unsaved > 0
                ? "\(count(unsaved, "video")) \(unsaved == 1 ? "hasn't" : "haven't") been saved to Photos and will be lost. This can't be undone."
                : "Copies saved to Photos aren't affected. This can't be undone."
        }
    }

    private func perform(_ action: CleanUp) {
        switch action {
        case .savedPhotos: deletePhotos(savedPhotos)
        case .savedVideos:
            for item in savedVideos { videos.delete(item) }
        case .allPhotos: deletePhotos(photos.items)
        case .allVideos: videos.deleteAll()
        }
        refresh()
    }

    private func deletePhotos(_ items: [PhotoItem]) {
        var failed = 0
        for item in items {
            do { try photos.delete(item) } catch { failed += 1 }
        }
        if failed > 0 {
            failureMessage = "\(count(failed, "photo")) couldn't be deleted. Try again, or restart the app."
        }
    }

    private func refresh() {
        freeSpace = RecordingLibrary.availableCapacity()
        lutSize = looks.luts.totalSize
    }

    private func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(value == 1 ? noun : noun + "s")"
    }
}
