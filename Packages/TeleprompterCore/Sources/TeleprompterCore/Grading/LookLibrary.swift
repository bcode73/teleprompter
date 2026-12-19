import Foundation

extension LookAdjustments {
    /// Both sets of adjustments applied together.
    public func combined(with other: LookAdjustments) -> LookAdjustments {
        var a = self
        a.exposure += other.exposure
        a.contrast += other.contrast
        a.saturation += other.saturation
        a.temperature += other.temperature
        a.tint += other.tint
        a.highlights += other.highlights
        a.shadows += other.shadows
        a.fade += other.fade
        a.vignette += other.vignette
        a.grain += other.grain
        a.sharpness += other.sharpness
        return a.clamped()
    }
}

/// The user's favourite presets and saved custom looks, stored on the
/// device.
public struct LookLibrary: Codable, Equatable, Sendable {
    public static let maximumCustomPresets = 60
    public static let maximumNameLength = 32
    public static let defaultCustomName = "My Look"

    /// Built-in preset IDs, most recently favourited last.
    public private(set) var favoriteIDs: [String] = []
    /// Newest first.
    public private(set) var customPresets: [CustomPreset] = []

    public init() {}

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
        let base: String?
        let adjustments: LookAdjustments
        switch selection.source {
        case .original:
            base = nil
            adjustments = selection.adjustments
        case .preset(let id):
            base = PresetCatalog.preset(withID: id) != nil ? id : nil
            adjustments = selection.adjustments
        case .custom(let id):
            let existing = customPreset(withID: id)
            base = existing?.basePresetID
            adjustments = (existing?.adjustments ?? LookAdjustments()).combined(with: selection.adjustments)
        }
        let preset = CustomPreset(
            name: uniqueName(for: name),
            basePresetID: base,
            adjustments: adjustments,
            intensity: selection.intensity,
            createdAt: date
        )
        customPresets.insert(preset, at: 0)
        return preset
    }

    public mutating func renameCustomPreset(id: UUID, to name: String) {
        guard let index = customPresets.firstIndex(where: { $0.id == id }) else { return }
        let others = customPresets.filter { $0.id != id }
        customPresets[index].name = Self.uniqueName(for: name, among: others)
    }

    public mutating func deleteCustomPreset(id: UUID) {
        customPresets.removeAll { $0.id == id }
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
        }
    }

    // MARK: Names

    func uniqueName(for name: String) -> String {
        Self.uniqueName(for: name, among: customPresets)
    }

    /// Trims and shortens the name, uses a default when empty, and adds a
    /// number when another custom preset already has it ("My Look 2").
    static func uniqueName(for name: String, among presets: [CustomPreset]) -> String {
        var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        if base.count > maximumNameLength {
            base = String(base.prefix(maximumNameLength)).trimmingCharacters(in: .whitespaces)
        }
        if base.isEmpty { base = defaultCustomName }
        let taken = Set(presets.map { $0.name.lowercased() })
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
