import SwiftUI
import TeleprompterCore

/// Groups shown as tabs above the thumbnails.
enum LookCategory: Hashable, Identifiable {
    case favorites
    case custom
    case collection(PresetCollection)

    var id: String {
        switch self {
        case .favorites: return "favorites"
        case .custom: return "custom"
        case .collection(let collection): return collection.rawValue
        }
    }

    var title: String {
        switch self {
        case .favorites: return "Favourites"
        case .custom: return "My Looks"
        case .collection(let collection): return collection.title
        }
    }

    var systemImage: String? {
        switch self {
        case .favorites: return "star.fill"
        case .custom: return "person.crop.square"
        case .collection: return nil
        }
    }
}

/// Choose and fine-tune a colour look: collections of preset thumbnails
/// rendered on the user's own picture, an intensity slider, before/after
/// comparison, favourites and saved custom looks.
///
/// Used over the camera in the recording studio and in the video editor.
/// The picker only reports changes through `onChange`; the owner applies
/// them (and decides what may change, e.g. not while recording).
struct LookPickerView: View {
    let selection: LookSelection
    let onChange: (LookSelection) -> Void
    /// Supplies the frame the thumbnails are rendered from.
    let thumbnailSource: () async -> CGImage?
    /// Nil hides the compare button.
    var isComparing: Bool?
    var onCompareChange: ((Bool) -> Void)?
    var onDone: (() -> Void)?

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
    @State private var lockedFeature: PremiumFeature?

    private var access: FeatureAccess { entitlements.access }
    private var library: LookLibrary { looks.library }
    private var hasLook: Bool { looks.resolve(selection) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            header
            categoryTabs
            thumbnailRow
            intensityRow
            actionRow
        }
        .padding(.vertical, Theme.Spacing.s)
        .task {
            if !hasChosenCategory {
                category = initialCategory
                hasChosenCategory = true
            }
            await refreshThumbnails()
        }
        .sheet(isPresented: $showsAdjustments) {
            LookAdjustmentsView(selection: selection, onChange: onChange)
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
            Text("Videos already recorded with it don't change.")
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

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: Theme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Look")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(looks.title(for: selection))
                    .font(.headline)
                    .lineLimit(1)
            }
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
                .buttonStyle(GlassCircleButtonStyle(diameter: 36, isActive: isComparing))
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
        if !library.favoriteIDs.isEmpty { result.append(.favorites) }
        if !library.customPresets.isEmpty || access.isAvailable(.customPresets) { result.append(.custom) }
        result += PresetCollection.allCases.map { .collection($0) }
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
                            if case .collection(let collection) = item,
                               access.showsProBadges,
                               !access.isAvailable(PremiumFeature.collectionFeature(for: collection)) {
                                ProBadge()
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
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
                LazyHStack(alignment: .top, spacing: Theme.Spacing.s) {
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
                    case .favorites:
                        ForEach(library.favoritePresets) { presetCell($0) }
                    case .custom:
                        customCells
                    case .collection(let collection):
                        ForEach(PresetCatalog.presets(in: collection)) { presetCell($0) }
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
            }
            .frame(height: 118)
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
            ForEach(library.customPresets) { preset in
                let isLocked = !access.isAvailable(.customPresets)
                LookThumbnailCell(
                    title: preset.name,
                    image: thumbnails.images[.custom(preset.id)],
                    isSelected: selection.source == .custom(preset.id),
                    isFavorite: false,
                    isLocked: isLocked && access.showsProBadges
                ) {
                    if isLocked {
                        lockedFeature = .customPresets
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
                    Button(role: .destructive) {
                        deleteTarget = preset
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .id(preset.id.uuidString)
            }
        }
    }

    private var intensityRow: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text("Intensity")
                .font(.subheadline.weight(.medium))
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
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, Theme.Spacing.m)
    }

    private var actionRow: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Button {
                if access.isAvailable(.advancedLookControls) {
                    showsAdjustments = true
                } else {
                    lockedFeature = .advancedLookControls
                }
            } label: {
                HStack(spacing: 4) {
                    Label("Adjust", systemImage: "slider.horizontal.3")
                    if access.showsProBadges && !access.isAvailable(.advancedLookControls) { ProBadge() }
                }
            }

            Button {
                if access.isAvailable(.customPresets) {
                    savePromptName = suggestedName
                    showsSavePrompt = true
                } else {
                    lockedFeature = .customPresets
                }
            } label: {
                HStack(spacing: 4) {
                    Label("Save Look", systemImage: "square.and.arrow.down")
                    if access.showsProBadges && !access.isAvailable(.customPresets) { ProBadge() }
                }
            }
            .disabled(!hasLook || !library.canSaveMoreCustomPresets)

            Spacer(minLength: 0)

            Button("Reset") {
                var reset = selection
                reset.intensity = defaultIntensity
                reset.adjustments = LookAdjustments()
                onChange(reset)
            }
            .disabled(selection.intensity == defaultIntensity && selection.adjustments.isZero)
            .accessibilityHint("Resets intensity and adjustments")
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .padding(.horizontal, Theme.Spacing.m)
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
        onChange(LookSelection(source: .custom(preset.id), intensity: preset.intensity))
        withAnimation(.snappy) { category = .custom }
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
        await thumbnails.generate(from: source, customPresets: library.customPresets)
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
            VStack(spacing: 6) {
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
                    .frame(width: 64, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                            .strokeBorder(isSelected ? Color.white : Color.white.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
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
                    .lineLimit(2)
                    .frame(width: 72, height: 26, alignment: .top)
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
