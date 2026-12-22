import CryptoKit
import SwiftUI
import TeleprompterCore

/// Fetches the LUT pack list and downloads packs into the look library.
///
/// The app only goes online here, when the user opens the LUT Packs screen
/// or taps Download. Each file is checked against the catalogue's size and
/// SHA-256 and parsed before it's stored; after that it works offline like
/// any imported LUT.
@MainActor
@Observable
final class LUTPackDownloader {
    enum CatalogState: Equatable {
        case idle
        case loading
        case loaded(LUTCatalog)
        case failed(String)
    }

    private(set) var state: CatalogState = .idle
    /// Pack ID → LUTs finished so far, while that pack downloads.
    private(set) var progress: [String: Int] = [:]
    var message: String?

    @ObservationIgnored private let base: URL
    @ObservationIgnored private let session: URLSession

    /// - Parameter configure: Lets tests route requests to a fake server.
    init(base: URL = Branding.lutPacksURL, configure: (URLSessionConfiguration) -> Void = { _ in }) {
        self.base = base
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configure(configuration)
        session = URLSession(configuration: configuration)
    }

    func loadCatalog() async {
        if case .loading = state { return }
        if case .loaded = state {} else { state = .loading }
        do {
            let data = try await fetch(base.appendingPathComponent("catalog.json"), limit: 512 * 1024)
            state = .loaded(try LUTCatalog.decode(data))
        } catch let problem as LUTCatalog.Problem {
            state = .failed(problem.description)
        } catch {
            if case .loaded = state { return }
            state = .failed(Self.describe(error))
        }
    }

    func isDownloading(_ pack: LUTPack) -> Bool { progress[pack.id] != nil }

    func downloadedCount(_ pack: LUTPack, in library: LookLibrary) -> Int {
        pack.luts.filter { library.importedLUT(fromSource: $0.id) != nil }.count
    }

    /// Downloads the pack's missing LUTs one at a time. Returns the
    /// library's copy of the pack's first LUT, to select it.
    @discardableResult
    func download(_ pack: LUTPack, into looks: LooksStore) async -> ImportedLUT? {
        guard progress[pack.id] == nil else { return nil }
        progress[pack.id] = downloadedCount(pack, in: looks.library)
        defer { progress[pack.id] = nil }
        var failed = 0
        var full = false
        for item in pack.luts where looks.library.importedLUT(fromSource: item.id) == nil {
            guard looks.library.canImportMoreLUTs else {
                full = true
                break
            }
            do {
                guard let url = LUTCatalog.url(for: item, base: base) else { throw URLError(.badURL) }
                let data = try await fetch(url, limit: item.bytes)
                guard data.count == item.bytes, Self.sha256(data) == item.sha256 else {
                    throw LUTStore.ImportError.unreadable
                }
                try looks.importDownloadedLUT(data, item: item)
            } catch {
                failed += 1
            }
            progress[pack.id] = downloadedCount(pack, in: looks.library)
        }
        if full {
            message = "Your LUT library is full (\(LookLibrary.maximumImportedLUTs) LUTs). Delete some to download more."
        } else if failed > 0 {
            message = failed == pack.luts.count
                ? "\(pack.name) couldn't be downloaded. Check your connection and try again."
                : "\(failed) of \(pack.luts.count) LUTs in \(pack.name) couldn't be downloaded. Tap Download to try again."
        }
        return pack.luts.lazy.compactMap { looks.library.importedLUT(fromSource: $0.id) }.first
    }

    /// Removes a pack's LUTs from the library. Returns their IDs, so a
    /// look using one of them can fall back to the original.
    @discardableResult
    func remove(_ pack: LUTPack, from looks: LooksStore) -> Set<UUID> {
        var removed = Set<UUID>()
        for item in pack.luts {
            if let lut = looks.library.importedLUT(fromSource: item.id) {
                looks.deleteLUT(lut)
                removed.insert(lut.id)
            }
        }
        return removed
    }

    /// Downloads a file, giving up as soon as it's larger than `limit`, so a
    /// wrong or oversized file on the server can't fill memory.
    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        if response.expectedContentLength > Int64(limit) { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(response.expectedContentLength))))
        var buffer = [UInt8]()
        buffer.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count == buffer.capacity {
                data.append(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                if data.count > limit { throw URLError(.dataLengthExceedsMaximum) }
            }
        }
        data.append(contentsOf: buffer)
        guard data.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "You're offline. Connect to the internet to see LUT packs."
            case .timedOut:
                return "The LUT list took too long to load. Try again."
            default:
                break
            }
        }
        return "The LUT packs couldn't be loaded. Try again later."
    }
}

/// Lists the downloadable LUT packs, with a colour preview of every LUT.
struct LUTPacksView: View {
    /// Called with the first LUT of a pack once it's downloaded.
    var onDownloaded: (ImportedLUT) -> Void = { _ in }
    /// Called with the IDs of LUTs removed with their pack.
    var onRemoved: (Set<UUID>) -> Void = { _ in }

    @Environment(LooksStore.self) private var looks
    @Environment(\.dismiss) private var dismiss
    @State private var downloader = LUTPackDownloader()
    @State private var removeTarget: LUTPack?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("LUT Packs")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .disabled(isDownloading)
                    }
                }
        }
        // Stay open until downloads finish, so their result and any error
        // are shown here and the look list refreshes once, at the end.
        .interactiveDismissDisabled(isDownloading)
        .task { await downloader.loadCatalog() }
        .alert("LUT Packs", isPresented: Binding(get: { downloader.message != nil }, set: { if !$0 { downloader.message = nil } })) {
            Button("OK", role: .cancel) { downloader.message = nil }
        } message: {
            Text(downloader.message ?? "")
        }
        .confirmationDialog(
            "Remove \(removeTarget?.name ?? "pack")?",
            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove LUTs", role: .destructive) {
                if let removeTarget { onRemoved(downloader.remove(removeTarget, from: looks)) }
                removeTarget = nil
            }
        } message: {
            Text("Its LUTs are removed from this iPhone. Photos and videos already made don't change. You can download it again later.")
        }
    }

    private var isDownloading: Bool { !downloader.progress.isEmpty }

    @ViewBuilder
    private var content: some View {
        switch downloader.state {
        case .idle, .loading:
            ProgressView("Loading LUT packs…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let reason):
            ContentUnavailableView {
                Label("No Connection", systemImage: "wifi.exclamationmark")
            } description: {
                Text(reason)
            } actions: {
                Button("Try Again") { Task { await downloader.loadCatalog() } }
                    .buttonStyle(.borderedProminent)
            }
        case .loaded(let catalog):
            List {
                Section {
                    ForEach(catalog.packs) { packRow($0) }
                } footer: {
                    Text("Original LUTs made for \(Branding.appName). Downloaded LUTs are saved on your iPhone, work offline and appear under LUTs in Looks.")
                }
            }
            .refreshable { await downloader.loadCatalog() }
        }
    }

    private func packRow(_ pack: LUTPack) -> some View {
        let done = downloader.downloadedCount(pack, in: looks.library)
        let isComplete = done == pack.luts.count
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name)
                        .font(.headline)
                    Text("\(pack.luts.count) LUTs · \(ByteCountFormatter.string(fromByteCount: Int64(pack.totalBytes), countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Theme.Spacing.s)
                packButton(pack, done: done, isComplete: isComplete)
            }
            Text(pack.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(pack.luts) { item in
                        LUTSwatch(item: item, isDownloaded: looks.library.importedLUT(fromSource: item.id) != nil)
                    }
                }
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .swipeActions {
            if done > 0 && !downloader.isDownloading(pack) {
                Button("Remove", role: .destructive) { removeTarget = pack }
            }
        }
    }

    @ViewBuilder
    private func packButton(_ pack: LUTPack, done: Int, isComplete: Bool) -> some View {
        if let finished = downloader.progress[pack.id] {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("\(finished) of \(pack.luts.count)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Downloading, \(finished) of \(pack.luts.count)")
        } else if isComplete {
            Label("Downloaded", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        } else {
            Button(done > 0 ? "Finish" : "Download") {
                Task {
                    if let first = await downloader.download(pack, into: looks) {
                        onDownloaded(first)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityHint("Downloads \(pack.luts.count - done) LUTs to this iPhone")
        }
    }
}

/// One LUT's preview: its look on a shadow, a skin tone and a sky.
private struct LUTSwatch: View {
    let item: LUTPackItem
    let isDownloaded: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(item.swatchColors.enumerated()), id: \.offset) { _, colour in
                    Color(.sRGB, red: colour.r, green: colour.g, blue: colour.b)
                }
            }
            .frame(width: 66, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isDownloaded {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .green)
                        .padding(3)
                }
            }
            Text(item.name)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 70)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name + (isDownloaded ? ", downloaded" : ""))
    }
}
