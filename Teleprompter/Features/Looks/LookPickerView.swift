import SwiftUI
import TeleprompterCore

/// Groups shown as tabs above the thumbnails.
enum LookCategory: Hashable, Identifiable {
    case recent
    case favorites
    case custom
    case collection(PresetCollection)
    case luts

    var id: String {
        switch self {
        case .recent: return "recent"
        case .favorites: return "favorites"
        case .custom: return "custom"
        case .collection(let collection): return collection.rawValue
        case .luts: return "luts"
        }
    }

    var title: String {
        switch self {
        case .recent: return "Recent"
        case .favorites: return "Favourites"
        case .custom: return "My Looks"
        case .collection(let collection): return collection.title
        case .luts: return "LUTs"
        }
    }

    var systemImage: String? {
        switch self {
        case .recent: return "clock"
        case .favorites: return "star.fill"
        case .custom: return "person.crop.square"
        case .collection: return nil
        case .luts: return "cube"
        }
    }
}

/// Choose and fine-tune a colour look: collections of preset thumbnails
/// rendered on the user's own picture, an intensity slider, before/after
/// comparison, recently used looks, favourites, saved custom looks and
/// imported LUTs.
///
/// Used by the photo and video cameras and both editors. The picker only
/// reports changes through `onChange`; the owner applies them (and decides
/// what may change, e.g. not while recording).
struct LookPickerView: View {
    let selection: LookSelection
    let onChange: (LookSelection) -> Void
    /// Supplies the frame the thumbnails are rendered from.
    let thumbnailSource: () async -> CGImage?
    /// Nil hides the compare button.
    var isComparing: Bool?
    var onCompareChange: ((Bool) -> Void)?
    var onDone: (() -> Void)?
    /// Where looks are applied: sRGB for video, Display P3 for photos.
    var colorSpace: CGColorSpace = GradingContext.displayColorSpace
    /// Called when an adjustment slider is released (for undo grouping).
    var onAdjustmentEditingEnded: (() -> Void)?

    @Environment(LooksStore.self) private var looks
    @Environment(EntitlementStore.self) private var entitlements

    @State private var thumbnails = LookThumbnailStore()
    @State private var category: LookCategory = .collection(.cinematic)
    @State private var hasChosenCategory = false
    @State private var showsAdjustments = false
    @State private var savePromptName = ""
    @State private var showsSavePrompt = false
    @State private var renameTarget: CustomPreset?
    @State private var renameText = ""
    @State private var deleteTarget: CustomPreset?
    @State private var lutRenameTarget: ImportedLUT?
    @State private var lutDeleteTarget: ImportedLUT?
    @State private var showsLUTImporter = false
    @State private var lutImportsFolder = false
    @State private var showsLUTPacks = false
    @State private var lutImportProgress: (done: Int, total: Int)?
    @State private var importError: String?
    @State private var lockedFeature: PremiumFeature?

    private var access: FeatureAccess { entitlements.access }
    private var library: LookLibrary { looks.library }
    private var hasLook: Bool { looks.resolve(selection) != nil }

    var body: some View {
        // Kept compact so most of the picture stays visible above it.
        VStack(alignment: .leading, spacing: 6) {
            header
            categoryTabs
            thumbnailRow
            intensityRow
        }
        .padding(.vertical, Theme.Spacing.xs)
        .task {
            if !hasChosenCategory {
                category = initialCategory
                hasChosenCategory = true
            }
            await refreshThumbnails()
        }
        .sheet(isPresented: $showsAdjustments) {
            LookAdjustmentsView(selection: selection, onChange: onChange, onEditingEnded: onAdjustmentEditingEnded)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .alert("Save Look", isPresented: $showsSavePrompt) {
            TextField("Name", text: $savePromptName)
            Button("Save") { saveCustomLook() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves this preset, intensity and adjustments as one of your looks.")
        }
        .alert("Rename Look", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let renameTarget { looks.renameCustomPreset(renameTarget, to: renameText) }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog(
            "Delete \(deleteTarget?.name ?? "look")?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Look", role: .destructive) { deleteCustomLook() }
        } message: {
            Text("Photos and videos already made with it don't change.")
        }
        .alert("Rename LUT", isPresented: Binding(get: { lutRenameTarget != nil }, set: { if !$0 { lutRenameTarget = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let lutRenameTarget { looks.renameLUT(lutRenameTarget, to: renameText) }
                lutRenameTarget = nil
            }
            Button("Cancel", role: .cancel) { lutRenameTarget = nil }
        }
        .confirmationDialog(
            "Delete \(lutDeleteTarget?.name ?? "LUT")?",
            isPresented: Binding(get: { lutDeleteTarget != nil }, set: { if !$0 { lutDeleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete LUT", role: .destructive) { deleteLUT() }
        } message: {
            Text("Looks saved with this LUT keep their other settings. Photos and videos already made don't change.")
        }
        .fileImporter(
            isPresented: $showsLUTImporter,
            allowedContentTypes: lutImportsFolder ? [.folder] : [LUTStore.cubeType, .data],
            // Several files, or several folders (each scanned with its subfolders).
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await importLUTs(from: urls) }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showsLUTPacks, onDismiss: { Task { await refreshThumbnails() } }) {
            LUTPacksView(onDownloaded: { first in
                onChange(LookSelection(source: .lut(first.id), intensity: 1))
                withAnimation(.snappy) { category = .luts }
            }, onRemoved: { removed in
                if case .lut(let id) = selection.source, removed.contains(id) {
                    onChange(.original)
                }
            })
        }
        .alert("Couldn't Import LUT", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .proPaywall($lockedFeature)
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(looks.title(for: selection))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityLabel("Look: \(looks.title(for: selection))")
            if case .preset(let id) = selection.source, let preset = PresetCatalog.preset(withID: id) {
                Button {
                    looks.toggleFavorite(preset)
                } label: {
                    Image(systemName: looks.isFavorite(preset) ? "star.fill" : "star")
                        .foregroundStyle(looks.isFavorite(preset) ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(looks.isFavorite(preset) ? "Remove from Favourites" : "Add to Favourites")
            }
            Spacer(minLength: Theme.Spacing.xs)
            if let isComparing, let onCompareChange {
                Button {
                    onCompareChange(!isComparing)
                } label: {
                    Label("Compare", systemImage: "rectangle.split.2x1")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(GlassCircleButtonStyle(diameter: 30, isActive: isComparing))
                .disabled(!hasLook)
                .accessibilityLabel("Compare before and after")
                .accessibilityValue(isComparing ? "On" : "Off")
            }
            if let onDone {
                Button("Done", action: onDone)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private var categories: [LookCategory] {
        var result: [LookCategory] = []
        if !library.recentLooks.isEmpty { result.append(.recent) }
        if !library.favoriteIDs.isEmpty { result.append(.favorites) }
        if !library.customPresets.isEmpty || access.isAvailable(.customPresets) { result.append(.custom) }
        result += PresetCollection.allCases.map { .collection($0) }
        if !library.importedLUTs.isEmpty || access.isAvailable(.lutImport) || access.showsProBadges { result.append(.luts) }
        return result
    }

    private var initialCategory: LookCategory {
        switch selection.source {
        case .original:
            return .collection(.cinematic)
        case .preset(let id):
            return PresetCatalog.preset(withID: id).map { .collection($0.collection) } ?? .collection(.cinematic)
        case .custom:
            return .custom
        case .lut:
            return .luts
        }
    }

    private var categoryTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(categories) { item in
                    Button {
                        withAnimation(.snappy) { category = item }
                    } label: {
                        HStack(spacing: 4) {
                            if let symbol = item.systemImage {
                                Image(systemName: symbol).font(.caption2)
                            }
                            Text(item.title)
                            if access.showsProBadges, let feature = lockFeature(for: item), !access.isAvailable(feature) {
                                ProBadge()
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(category == item ? Color.black : Color.primary)
                        .background(category == item ? Color.white : Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(category == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
        }
    }

    private var thumbnailRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Theme.Spacing.xs) {
                    LookThumbnailCell(
                        title: "Original",
                        image: thumbnails.images[.original],
                        isSelected: selection.source == .original,
                        isFavorite: false,
                        isLocked: false
                    ) {
                        onChange(.original)
                    }
                    .id("original")

                    switch category {
                    case .recent:
                        ForEach(library.recentLooks, id: \.self) { recentCell($0) }
                    case .favorites:
                        ForEach(library.favoritePresets) { presetCell($0) }
                    case .custom:
                        customCells
                    case .collection(let collection):
                        ForEach(PresetCatalog.presets(in: collection)) { presetCell($0) }
                    case .luts:
                        lutCells
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }
            .frame(height: 74)
            .onAppear {
                if let id = selectedCellID { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var selectedCellID: String? {
        switch selection.source {
        case .original: return nil
        case .preset(let id): return id
        case .custom(let id): return id.uuidString
        case .lut(let id): return "lut-" + id.uuidString
        }
    }

    private func lockFeature(for category: LookCategory) -> PremiumFeature? {
        switch category {
        case .collection(let collection): return PremiumFeature.collectionFeature(for: collection)
        case .luts: return .lutImport
        case .recent, .favorites, .custom: return nil
        }
    }

    @ViewBuilder
    private func recentCell(_ source: LookSelection.Source) -> some View {
        switch source {
        case .original:
            EmptyView()
        case .preset(let id):
            if let preset = PresetCatalog.preset(withID: id) { presetCell(preset) }
        case .custom(let id):
            if let preset = library.customPreset(withID: id) { customCell(preset) }
        case .lut(let id):
            if let lut = library.importedLUT(withID: id) { lutCell(lut) }
        }
    }

    private func presetCell(_ preset: LookPreset) -> some View {
        let isLocked = !access.isAvailable(preset)
        return LookThumbnailCell(
            title: preset.name,
            image: thumbnails.images[.preset(preset.id)],
            isSelected: selection.source == .preset(preset.id),
            isFavorite: looks.isFavorite(preset),
            isLocked: isLocked && access.showsProBadges
        ) {
            if isLocked {
                lockedFeature = access.requiredFeature(for: preset)
            } else if selection.source != .preset(preset.id) {
                // A new preset starts at full strength, without the previous
                // preset's adjustments.
                onChange(LookSelection(source: .preset(preset.id), intensity: 1))
            }
        }
        .contextMenu {
            Button {
                looks.toggleFavorite(preset)
            } label: {
                if looks.isFavorite(preset) {
                    Label("Remove from Favourites", systemImage: "star.slash")
                } else {
                    Label("Add to Favourites", systemImage: "star")
                }
            }
            Button {
                duplicate(preset)
            } label: {
                Label("Duplicate as My Look", systemImage: "plus.square.on.square")
            }
            .disabled(!library.canSaveMoreCustomPresets)
        }
        .accessibilityHint(preset.summary)
        .id(preset.id)
    }

    @ViewBuilder
    private var customCells: some View {
        if library.customPresets.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("No saved looks yet")
                    .font(.footnote.weight(.semibold))
                Text("Pick a preset, adjust it, then tap Save Look.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 170, height: 96, alignment: .leading)
        } else {
            ForEach(library.customPresets) { customCell($0) }
        }
    }

    private func customCell(_ preset: CustomPreset) -> some View {
        let isLocked = !access.isAvailable(.customPresets)
            || (preset.lutID != nil && !access.isAvailable(.lutImport))
        return LookThumbnailCell(
            title: preset.name,
            image: thumbnails.images[.custom(preset.id)],
            isSelected: selection.source == .custom(preset.id),
            isFavorite: false,
            isLocked: isLocked && access.showsProBadges
        ) {
            if isLocked {
                lockedFeature = access.isAvailable(.customPresets) ? .lutImport : .customPresets
            } else if selection.source != .custom(preset.id) {
                onChange(LookSelection(source: .custom(preset.id), intensity: preset.intensity))
            }
        }
        .contextMenu {
            Button {
                renameText = preset.name
                renameTarget = preset
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                if let copy = looks.duplicate(preset) { select(copy) }
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            .disabled(!library.canSaveMoreCustomPresets)
            Button(role: .destructive) {
                deleteTarget = preset
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .id(preset.id.uuidString)
    }

    @ViewBuilder
    private var lutCells: some View {
        Menu {
            Button {
                startLUTImport(folder: false)
            } label: {
                Label("Choose Files", systemImage: "doc.on.doc")
            }
            Button {
                startLUTImport(folder: true)
            } label: {
                Label("Choose Folders", systemImage: "folder")
            }
            Divider()
            Button {
                if access.isAvailable(.lutImport) {
                    showsLUTPacks = true
                } else {
                    lockedFeature = .lutImport
                }
            } label: {
                Label("Get LUT Packs", systemImage: "arrow.down.circle")
            }
        } label: {
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 54, height: 54)
                    .overlay {
                        if lutImportProgress != nil {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                        }
                    }
                Text(lutImportProgress.map { "\($0.done) of \($0.total)" } ?? "Add LUTs")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 60, height: 14, alignment: .top)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(!library.canImportMoreLUTs || lutImportProgress != nil)
        .accessibilityLabel("Add LUTs: import files or folders, or download LUT packs")

        ForEach(library.importedLUTs) { lutCell($0) }
    }

    private func lutCell(_ lut: ImportedLUT) -> some View {
        let isLocked = !access.isAvailable(.lutImport)
        return LookThumbnailCell(
            title: lut.name,
            image: thumbnails.images[.lut(lut.id)],
            isSelected: selection.source == .lut(lut.id),
            isFavorite: false,
            isLocked: isLocked && access.showsProBadges
        ) {
            if isLocked {
                lockedFeature = .lutImport
            } else if selection.source != .lut(lut.id) {
                onChange(LookSelection(source: .lut(lut.id), intensity: 1))
            }
        }
        .contextMenu {
            Button {
                renameText = lut.name
                lutRenameTarget = lut
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button(role: .destructive) {
                lutDeleteTarget = lut
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityHint("Imported LUT")
        .id("lut-" + lut.id.uuidString)
    }

    /// Intensity with the look's actions beside it, on one line.
    private var intensityRow: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { selection.intensity },
                    set: { value in
                        var updated = selection
                        updated.intensity = value
                        onChange(updated)
                    }
                ),
                in: 0...1
            )
            .disabled(selection.source == .original && selection.adjustments.isZero)
            .accessibilityLabel("Intensity")
            .accessibilityValue("\(Int((selection.intensity * 100).rounded())) percent")
            Text("\(Int((selection.intensity * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
            actionButtons
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            Button {
                if access.isAvailable(.advancedLookControls) {
                    showsAdjustments = true
                } else {
                    lockedFeature = .advancedLookControls
                }
            } label: {
                LookActionIcon(symbol: "slider.horizontal.3", isLocked: access.showsProBadges && !access.isAvailable(.advancedLookControls))
            }
            .accessibilityLabel("Adjust")

            if case .custom(let id) = selection.source,
               !selection.adjustments.isZero || selection.intensity != library.customPreset(withID: id)?.intensity,
               access.isAvailable(.customPresets) {
                Menu {
                    Button {
                        onChange(looks.updateCustomPreset(from: selection))
                        Task { await refreshThumbnails() }
                    } label: {
                        Label("Update “\(looks.title(for: selection))”", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        savePromptName = suggestedName
                        showsSavePrompt = true
                    } label: {
                        Label("Save as New Look", systemImage: "plus.square.on.square")
                    }
                    .disabled(!library.canSaveMoreCustomPresets)
                } label: {
                    LookActionIcon(symbol: "square.and.arrow.down", isLocked: false)
                }
                .accessibilityLabel("Save Look")
            } else {
                Button {
                    if access.isAvailable(.customPresets) {
                        savePromptName = suggestedName
                        showsSavePrompt = true
                    } else {
                        lockedFeature = .customPresets
                    }
                } label: {
                    LookActionIcon(symbol: "square.and.arrow.down", isLocked: access.showsProBadges && !access.isAvailable(.customPresets))
                }
                .disabled(!hasLook || !library.canSaveMoreCustomPresets)
                .accessibilityLabel("Save Look")
            }

            Button {
                var reset = selection
                reset.intensity = defaultIntensity
                reset.adjustments = LookAdjustments()
                onChange(reset)
            } label: {
                LookActionIcon(symbol: "arrow.uturn.backward", isLocked: false)
            }
            .disabled(selection.intensity == defaultIntensity && selection.adjustments.isZero)
            .accessibilityLabel("Reset")
            .accessibilityHint("Resets intensity and adjustments")
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    /// Full strength for presets; a custom look's own saved intensity.
    private var defaultIntensity: Double {
        if case .custom(let id) = selection.source, let preset = library.customPreset(withID: id) {
            return preset.intensity
        }
        return 1
    }

    private var suggestedName: String {
        switch selection.source {
        case .original: return "My Look"
        default: return "My " + looks.title(for: selection)
        }
    }

    private func saveCustomLook() {
        guard let preset = looks.saveCustomPreset(named: savePromptName, from: selection) else { return }
        select(preset)
    }

    private func duplicate(_ preset: LookPreset) {
        guard access.isAvailable(.customPresets) else {
            lockedFeature = .customPresets
            return
        }
        if let copy = looks.duplicate(preset) { select(copy) }
    }

    /// Selects a newly created custom look and shows it in My Looks.
    private func select(_ preset: CustomPreset) {
        onChange(LookSelection(source: .custom(preset.id), intensity: preset.intensity))
        withAnimation(.snappy) { category = .custom }
        Task { await refreshThumbnails() }
    }

    private func startLUTImport(folder: Bool) {
        guard access.isAvailable(.lutImport) else {
            lockedFeature = .lutImport
            return
        }
        lutImportsFolder = folder
        showsLUTImporter = true
    }

    /// Imports .cube files, or every .cube file in a folder and its
    /// subfolders (a whole LUT pack at once). The first one imported is
    /// selected; files that fail are listed.
    private func importLUTs(from urls: [URL]) async {
        var scoped: [URL] = []
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
        var files: [URL] = []
        for url in urls {
            // Access to a picked folder covers the files inside it while
            // they're read; it ends when the import finishes.
            if url.startAccessingSecurityScopedResource() { scoped.append(url) }
            let isFolder = url.hasDirectoryPath
                || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isFolder {
                files += Self.cubeFiles(in: url)
            } else {
                files.append(url)
            }
        }
        guard !files.isEmpty else {
            importError = "No .cube files were found in that folder."
            return
        }
        var first: ImportedLUT?
        var failures: [String] = []
        var skipped = 0
        lutImportProgress = (0, files.count)
        for (index, url) in files.enumerated() {
            guard library.canImportMoreLUTs else {
                skipped = files.count - index
                break
            }
            do {
                let lut = try looks.importLUT(from: url)
                if first == nil { first = lut }
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
            lutImportProgress = (index + 1, files.count)
            await Task.yield()
        }
        lutImportProgress = nil
        if let first {
            onChange(LookSelection(source: .lut(first.id), intensity: 1))
            withAnimation(.snappy) { category = .luts }
            await refreshThumbnails()
        }
        var problems: [String] = Array(failures.prefix(4))
        if failures.count > 4 { problems.append("and \(failures.count - 4) more couldn't be read.") }
        if skipped > 0 {
            problems.append("\(skipped) not imported: the library holds up to \(LookLibrary.maximumImportedLUTs) LUTs.")
        }
        if !problems.isEmpty { importError = problems.joined(separator: "\n") }
    }

    /// Every .cube file in a folder and its subfolders, in name order.
    private static func cubeFiles(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "cube" {
            result.append(url)
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    private func deleteLUT() {
        guard let lut = lutDeleteTarget else { return }
        lutDeleteTarget = nil
        if selection.source == .lut(lut.id) {
            onChange(.original)
        }
        looks.deleteLUT(lut)
        Task { await refreshThumbnails() }
    }

    private func deleteCustomLook() {
        guard let preset = deleteTarget else { return }
        deleteTarget = nil
        if selection.source == .custom(preset.id) {
            onChange(.original)
        }
        looks.deleteCustomPreset(preset)
    }

    private func refreshThumbnails() async {
        let source = await thumbnailSource()
        await thumbnails.generate(from: source, looks: looks, colorSpace: colorSpace)
    }
}

/// One look in the picker: its thumbnail and name.
struct LookThumbnailCell: View {
    let title: String
    let image: UIImage?
    let isSelected: Bool
    let isFavorite: Bool
    let isLocked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Rectangle()
                                .fill(Color.white.opacity(0.08))
                                .overlay { ProgressView().controlSize(.small) }
                        }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                            .strokeBorder(isSelected ? Color.white : Color.white.opacity(0.15), lineWidth: isSelected ? 2 : 1)
                    }

                    if isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.55), in: Circle())
                            .padding(4)
                    } else if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.yellow)
                            .padding(4)
                            .background(.black.opacity(0.45), in: Circle())
                            .padding(4)
                    }
                }
                Text(title)
                    .font(.caption2.weight(isSelected ? .bold : .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 60, height: 14, alignment: .top)
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isLocked ? "Pro" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A small round icon for the look panel's actions.
private struct LookActionIcon: View {
    let symbol: String
    let isLocked: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(Color.white.opacity(0.14), in: Circle())
            .overlay(alignment: .topTrailing) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(3)
                        .background(Color.yellow, in: Circle())
                        .offset(x: 3, y: -3)
                }
            }
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(Circle())
    }
}

/// A small "PRO" tag shown next to Pro features once payments are live.
struct ProBadge: View {
    var body: some View {
        Text("PRO")
            .font(.system(size: 9, weight: .heavy))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .foregroundStyle(.black)
            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .accessibilityLabel("Pro")
    }
}
