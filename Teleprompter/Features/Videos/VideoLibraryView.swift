import SwiftUI
import TeleprompterCore

/// Every video recorded in the app, newest first.
struct VideoLibraryView: View {
    @Environment(RecordingLibrary.self) private var library
    @State private var pendingDeletion: RecordingItem?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: Theme.Spacing.s)]

    var body: some View {
        Group {
            if !library.isLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if library.items.isEmpty {
                ContentUnavailableView {
                    Label("No Videos Yet", systemImage: "video.badge.plus")
                } description: {
                    Text("Videos you record with the teleprompter appear here. They stay on this iPhone unless you save or share them.")
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: Theme.Spacing.s) {
                        ForEach(library.items) { item in
                            NavigationLink(value: item) {
                                VideoTile(item: item)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                ShareLink(item: library.url(for: item)) {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                                Button(role: .destructive) {
                                    pendingDeletion = item
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(Theme.Spacing.m)

                    Text(storageSummary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, Theme.Spacing.l)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .navigationTitle("Videos")
        .navigationDestination(for: RecordingItem.self) { item in
            VideoDetailView(item: item)
        }
        .refreshable {
            await library.load()
        }
        .confirmationDialog(
            "Delete this video?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { item in
            Button("Delete Video", role: .destructive) {
                withAnimation { library.delete(item) }
            }
        } message: { item in
            Text(item.savedToPhotos
                 ? "It will be removed from this app. The copy in your photo library is not affected."
                 : "This video hasn't been saved to Photos. Deleting it can't be undone.")
        }
    }

    private var storageSummary: String {
        let count = library.items.count
        return "\(count) \(count == 1 ? "video" : "videos") · \(DurationFormatting.fileSize(library.totalSize))"
    }
}

/// A thumbnail with duration and details.
private struct VideoTile: View {
    let item: RecordingItem
    @Environment(RecordingLibrary.self) private var library
    @State private var thumbnail: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle()
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .aspectRatio(item.isPortrait ? 3 / 4 : 16 / 10, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        } else {
                            Image(systemName: "video.fill")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .clipped()

                Text(DurationFormatting.clock(item.duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.scriptTitle ?? "Recording")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(item.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    if item.savedToPhotos {
                        Image(systemName: "photo.badge.checkmark")
                            .accessibilityLabel("Saved to Photos")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .task(id: item.id) {
            if let cached = library.cachedThumbnail(for: item) {
                thumbnail = cached
                return
            }
            let image = await library.thumbnail(for: item)
            withAnimation(.easeOut(duration: 0.2)) { thumbnail = image }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.scriptTitle ?? "Recording"), \(DurationFormatting.clock(item.duration))")
    }
}
