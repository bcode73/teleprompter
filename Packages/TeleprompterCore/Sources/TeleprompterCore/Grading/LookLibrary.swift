import Foundation

/// The user's favourite presets, recently used looks, saved custom looks
/// and imported LUTs, stored on the device. Shared by photos and videos.
public struct LookLibrary: Codable, Equatable, Sendable {
    public static let maximumCustomPresets = 60
    public static let maximumImportedLUTs = 120
    public static let maximumRecents = 12
    public static let maximumNameLength = 32
    public static let defaultCustomName = "My Look"

    /// Built-in preset IDs, most recently favourited last.
    public private(set) var favoriteIDs: [String] = []
    /// Newest first.
    public private(set) var customPresets: [CustomPreset] = []
    /// Newest first.
    public private(set) var importedLUTs: [ImportedLUT] = []
    /// Most recently used first; never `.original`.
    public private(set) var recentSources: [LookSelection.Source] = []

    public init() {}

    // MARK: Recently used

    /// Records that a look was used (applied to a photo, recorded or
    /// exported), moving it to the front of the recent list.
    public mutating func noteUsed(_ selection: LookSelection) {
        let source = validated(selection).source
        guard source != .original else { return }
        recentSources.removeAll { $0 == source }
        recentSources.insert(source, at: 0)
        if recentSources.count > Self.maximumRecents {
            recentSources.removeLast(recentSources.count - Self.maximumRecents)
        }
    }

    /// Recent looks that still exist.
    public var recentLooks: [LookSelection.Source] {
        recentSources.filter { validated(LookSelection(source: $0)).source == $0 }
    }

    public mutating func clearRecents() {
        recentSources.removeAll()
    }

    // MARK: Favourites

    public func isFavorite(_ presetID: String) -> Bool {
        favoriteIDs.contains(presetID)
    }

    /// Favourited presets in catalogue order.
    public var favoritePresets: [LookPreset] {
        PresetCatalog.all.filter { favoriteIDs.contains($0.id) }
    }

    /// Adds or removes a built-in preset from favourites. Unknown IDs are
    /// ignored.
    public mutating func toggleFavorite(_ presetID: String) {
        if let index = favoriteIDs.firstIndex(of: presetID) {
            favoriteIDs.remove(at: index)
        } else if PresetCatalog.preset(withID: presetID) != nil {
            favoriteIDs.append(presetID)
        }
    }

    // MARK: Custom presets

    public func customPreset(withID id: UUID) -> CustomPreset? {
        customPresets.first { $0.id == id }
    }

    public var canSaveMoreCustomPresets: Bool {
        customPresets.count < Self.maximumCustomPresets
    }

    /// Saves the selection (its base, adjustments and intensity) as a new
    /// custom preset and returns it, or nil if the library is full.
    @discardableResult
    public mutating func saveCustomPreset(named name: String, from selection: LookSelection, date: Date = Date()) -> CustomPreset? {
        guard canSaveMoreCustomPresets else { return nil }
        var base: String?
        var lutID: UUID?
        let adjustments: LookAdjustments
        switch selection.source {
        case .original:
            adjustments = selection.adjustments
        case .preset(let id):
            base = PresetCatalog.preset(withID: id) != nil ? id : nil
            adjustments = selection.adjustments
        case .custom(let id):
            let existing = customPreset(withID: id)
            base = existing?.basePresetID
            lutID = existing?.lutID
            adjustments = (existing?.adjustments ?? LookAdjustments()).combined(with: selection.adjustments)
        case .lut(let id):
            lutID = importedLUT(withID: id)?.id
            adjustments = selection.adjustments
        }
        let preset = CustomPreset(
            name: uniqueName(for: name),
            basePresetID: base,
            lutID: lutID,
            adjustments: adjustments,
            intensity: selection.intensity,
            createdAt: date
        )
        customPresets.insert(preset, at: 0)
        return preset
    }

    /// A copy of a built-in preset as a custom preset that can then be
    /// modified ("Golden Hour Copy").
    @discardableResult
    public mutating func duplicatePreset(id presetID: String, date: Date = Date()) -> CustomPreset? {
        guard let preset = PresetCatalog.preset(withID: presetID) else { return nil }
        return saveCustomPreset(named: "\(preset.name) Copy", from: LookSelection(source: .preset(presetID)), date: date)
    }

    /// A copy of a custom preset, placed first.
    @discardableResult
    public mutating func duplicateCustomPreset(id: UUID, date: Date = Date()) -> CustomPreset? {
        guard canSaveMoreCustomPresets, let original = customPreset(withID: id) else { return nil }
        let copy = CustomPreset(
            name: uniqueName(for: "\(original.name) Copy"),
            basePresetID: original.basePresetID,
            lutID: original.lutID,
            adjustments: original.adjustments,
            intensity: original.intensity,
            createdAt: date
        )
        customPresets.insert(copy, at: 0)
        return copy
    }

    /// Folds a selection of a custom preset (its adjustments and intensity)
    /// into that preset, and returns the selection that now shows the same
    /// look without extra adjustments.
    public mutating func updateCustomPreset(from selection: LookSelection) -> LookSelection {
        guard case .custom(let id) = selection.source,
              let index = customPresets.firstIndex(where: { $0.id == id }) else { return selection }
        customPresets[index].adjustments = customPresets[index].adjustments.combined(with: selection.adjustments)
        customPresets[index].intensity = selection.intensity
        return LookSelection(source: selection.source, intensity: selection.intensity)
    }

    public mutating func renameCustomPreset(id: UUID, to name: String) {
        guard let index = customPresets.firstIndex(where: { $0.id == id }) else { return }
        let others = customPresets.filter { $0.id != id }.map(\.name)
        customPresets[index].name = Self.uniqueName(for: name, among: others)
    }

    public mutating func deleteCustomPreset(id: UUID) {
        customPresets.removeAll { $0.id == id }
        recentSources.removeAll { $0 == .custom(id) }
    }

    // MARK: Imported LUTs

    public func importedLUT(withID id: UUID) -> ImportedLUT? {
        importedLUTs.first { $0.id == id }
    }

    /// The library's copy of a downloaded pack LUT, if it has one.
    public func importedLUT(fromSource sourceID: String) -> ImportedLUT? {
        importedLUTs.first { $0.sourceID == sourceID }
    }

    public var canImportMoreLUTs: Bool {
        importedLUTs.count < Self.maximumImportedLUTs
    }

    /// Lists a newly imported LUT (the app stores its table under the
    /// returned ID), or returns nil if the library is full.
    @discardableResult
    public mutating func addImportedLUT(named name: String, id: UUID = UUID(), date: Date = Date(), sourceID: String? = nil) -> ImportedLUT? {
        guard canImportMoreLUTs else { return nil }
        if let sourceID, importedLUT(fromSource: sourceID) != nil { return nil }
        let lut = ImportedLUT(id: id, name: Self.uniqueName(for: name, among: importedLUTs.map(\.name), fallback: "LUT"), importedAt: date, sourceID: sourceID)
        importedLUTs.insert(lut, at: 0)
        return lut
    }

    public mutating func renameImportedLUT(id: UUID, to name: String) {
        guard let index = importedLUTs.firstIndex(where: { $0.id == id }) else { return }
        let others = importedLUTs.filter { $0.id != id }.map(\.name)
        importedLUTs[index].name = Self.uniqueName(for: name, among: others, fallback: "LUT")
    }

    /// Removes a LUT from the library; custom presets built on it keep
    /// their other settings.
    public mutating func deleteImportedLUT(id: UUID) {
        importedLUTs.removeAll { $0.id == id }
        recentSources.removeAll { $0 == .lut(id) }
        for index in customPresets.indices where customPresets[index].lutID == id {
            customPresets[index].lutID = nil
        }
    }

    /// The selection to use once the library has changed: a selection that
    /// points at a deleted custom preset falls back to the original image.
    public func validated(_ selection: LookSelection) -> LookSelection {
        switch selection.source {
        case .original:
            return selection
        case .preset(let id):
            return PresetCatalog.preset(withID: id) == nil ? .original : selection
        case .custom(let id):
            return customPreset(withID: id) == nil ? .original : selection
        case .lut(let id):
            return importedLUT(withID: id) == nil ? .original : selection
        }
    }

    /// Resolves a selection against this library (see `LookSelection.resolve`).
    public func resolve(_ selection: LookSelection, loadLUT: (UUID) -> CubeLUT? = { _ in nil }) -> ResolvedLook? {
        validated(selection).resolve(customPresets: customPresets, loadLUT: loadLUT)
    }

    public func title(for selection: LookSelection) -> String {
        validated(selection).title(customPresets: customPresets, luts: importedLUTs)
    }

    // MARK: Names

    func uniqueName(for name: String) -> String {
        Self.uniqueName(for: name, among: customPresets.map(\.name))
    }

    /// Trims and shortens the name, uses a default when empty, and adds a
    /// number when another custom preset already has it ("My Look 2").
    static func uniqueName(for name: String, among names: [String], fallback: String = defaultCustomName) -> String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if base.count > maximumNameLength {
            base = String(base.prefix(maximumNameLength)).trimmingCharacters(in: .whitespaces)
        }
        if base.isEmpty { base = fallback }
        let taken = Set(names.map { $0.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) {
            number += 1
        }
        return "\(base) \(number)"
    }

    // MARK: Coding

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ids: [String] = c.decode(.favoriteIDs, default: [])
        var seen = Set<String>()
        favoriteIDs = ids.filter { PresetCatalog.preset(withID: $0) != nil && seen.insert($0).inserted }
        let presets: [CustomPreset] = c.decode(.customPresets, default: [])
        customPresets = Array(presets.prefix(Self.maximumCustomPresets))
        let luts: [ImportedLUT] = c.decode(.importedLUTs, default: [])
        importedLUTs = Array(luts.prefix(Self.maximumImportedLUTs))
        let recents: [LookSelection.Source] = c.decode(.recentSources, default: [])
        var seenRecents = Set<LookSelection.Source>()
        recentSources = Array(recents.filter { source in
            seenRecents.insert(source).inserted && source != .original && validated(LookSelection(source: source)).source == source
        }.prefix(Self.maximumRecents))
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public static func decode(from data: Data?) -> LookLibrary {
        guard let data, let library = try? JSONDecoder().decode(LookLibrary.self, from: data) else {
            return LookLibrary()
        }
        return library
    }
}
