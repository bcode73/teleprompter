import Foundation

/// A user-saved combination of a base preset, adjustments and intensity.
public struct CustomPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// The built-in preset it starts from, or nil for the original image.
    public var basePresetID: String?
    /// An imported LUT applied before the grade, if any.
    public var lutID: UUID?
    public var adjustments: LookAdjustments
    public var intensity: Double
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        basePresetID: String?,
        lutID: UUID? = nil,
        adjustments: LookAdjustments,
        intensity: Double,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.basePresetID = basePresetID
        self.lutID = lutID
        self.adjustments = adjustments.clamped()
        self.intensity = intensity.clamped(to: 0...1)
        self.createdAt = createdAt
    }

    /// The full grade this custom preset produces.
    public var grade: ColorGrade {
        let base = basePresetID.flatMap(PresetCatalog.preset(withID:))?.grade ?? .neutral
        return base.adding(adjustments)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = c.decode(.name, default: "Custom")
        basePresetID = c.decode(.basePresetID, default: nil)
        lutID = c.decode(.lutID, default: nil)
        adjustments = c.decode(.adjustments, default: LookAdjustments())
        intensity = c.decode(.intensity, default: 1.0).clamped(to: 0...1)
        createdAt = c.decode(.createdAt, default: Date())
    }
}

/// The look currently chosen for recording (or in the editor): what it is
/// based on, how strongly it is applied, and any adjustments on top.
public struct LookSelection: Codable, Equatable, Sendable {

    public enum Source: Codable, Hashable, Sendable {
        case original
        case preset(String)
        case custom(UUID)
        /// An imported LUT, with the selection's adjustments on top.
        case lut(UUID)
    }

    public var source: Source = .original
    /// 0...1: blends the original image (0) with the graded image (1).
    public var intensity: Double = 1
    public var adjustments = LookAdjustments()

    public init(source: Source = .original, intensity: Double = 1, adjustments: LookAdjustments = LookAdjustments()) {
        self.source = source
        self.intensity = intensity.clamped(to: 0...1)
        self.adjustments = adjustments.clamped()
    }

    public static let original = LookSelection()

    /// The grade, LUT and intensity to render, or nil when the image is
    /// left untouched (so the renderer can skip processing entirely).
    /// `loadLUT` returns an imported table by ID; a LUT that can't be
    /// loaded is left out.
    public func resolve(customPresets: [CustomPreset], loadLUT: (UUID) -> CubeLUT? = { _ in nil }) -> ResolvedLook? {
        let base: ColorGrade
        var lutID: UUID?
        switch source {
        case .original:
            base = .neutral
        case .preset(let id):
            base = PresetCatalog.preset(withID: id)?.grade ?? .neutral
        case .custom(let id):
            let preset = customPresets.first { $0.id == id }
            base = preset?.grade ?? .neutral
            lutID = preset?.lutID
        case .lut(let id):
            base = .neutral
            lutID = id
        }
        let grade = base.adding(adjustments)
        let lut = lutID.flatMap { id in loadLUT(id).map { AppliedLUT(id: id, lut: $0) } }
        guard !grade.isNeutral || lut != nil, intensity > 0 else { return nil }
        return ResolvedLook(grade: grade, lut: lut, intensity: intensity)
    }

    /// Display name for the source.
    public func title(customPresets: [CustomPreset], luts: [ImportedLUT] = []) -> String {
        switch source {
        case .original:
            return "Original"
        case .preset(let id):
            return PresetCatalog.preset(withID: id)?.name ?? "Original"
        case .custom(let id):
            return customPresets.first { $0.id == id }?.name ?? "Original"
        case .lut(let id):
            return luts.first { $0.id == id }?.name ?? "LUT"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = c.decode(.source, default: Source.original)
        intensity = c.decode(.intensity, default: 1.0).clamped(to: 0...1)
        adjustments = c.decode(.adjustments, default: LookAdjustments())
    }
}

/// What the renderer needs: a valid grade, an optional imported LUT
/// (applied first) and how strongly to apply them.
public struct ResolvedLook: Equatable, Sendable {
    public var grade: ColorGrade
    public var lut: AppliedLUT?
    public var intensity: Double

    public init(grade: ColorGrade, lut: AppliedLUT? = nil, intensity: Double) {
        self.grade = grade.clamped()
        self.lut = lut
        self.intensity = intensity.clamped(to: 0...1)
    }

    /// True when the per-pixel colour table changes colours.
    public var hasColorTransform: Bool { grade.hasColorTransform || lut != nil }
}
