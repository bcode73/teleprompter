import CoreImage
import Observation
import SwiftUI
import TeleprompterCore

/// One adjustment slider in the photo editor.
enum PhotoAdjustment: String, CaseIterable, Identifiable {
    case exposure, brightness, contrast, highlights, shadows
    case saturation, vibrance, warmth, tint
    case gamma, fade, vignette, grain, sharpness

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exposure: return "Exposure"
        case .brightness: return "Brightness"
        case .contrast: return "Contrast"
        case .highlights: return "Highlights"
        case .shadows: return "Shadows"
        case .saturation: return "Saturation"
        case .vibrance: return "Vibrance"
        case .warmth: return "Warmth"
        case .tint: return "Tint"
        case .gamma: return "Gamma"
        case .fade: return "Fade"
        case .vignette: return "Vignette"
        case .grain: return "Film Grain"
        case .sharpness: return "Sharpness"
        }
    }

    var systemImage: String {
        switch self {
        case .exposure: return "plusminus.circle"
        case .brightness: return "sun.min"
        case .contrast: return "circle.lefthalf.filled"
        case .highlights: return "sun.max"
        case .shadows: return "moon"
        case .saturation: return "drop"
        case .vibrance: return "drop.halffull"
        case .warmth: return "thermometer.medium"
        case .tint: return "eyedropper"
        case .gamma: return "chart.line.uptrend.xyaxis"
        case .fade: return "circle.dotted"
        case .vignette: return "circle.circle"
        case .grain: return "circle.grid.3x3"
        case .sharpness: return "triangle"
        }
    }

    var keyPath: WritableKeyPath<LookAdjustments, Double> {
        switch self {
        case .exposure: return \.exposure
        case .brightness: return \.brightness
        case .contrast: return \.contrast
        case .highlights: return \.highlights
        case .shadows: return \.shadows
        case .saturation: return \.saturation
        case .vibrance: return \.vibrance
        case .warmth: return \.temperature
        case .tint: return \.tint
        case .gamma: return \.gamma
        case .fade: return \.fade
        case .vignette: return \.vignette
        case .grain: return \.grain
        case .sharpness: return \.sharpness
        }
    }

    /// Part of advanced photo editing (light, colour and tone stay basic).
    var isAdvanced: Bool {
        switch self {
        case .gamma, .fade, .vignette, .grain, .sharpness: return true
        default: return false
        }
    }
}

/// Edits one photo without touching its original: every change goes into
/// a recipe (with undo and redo), shown on a screen-sized working copy
/// rendered by the same `PhotoRenderer` as the full-resolution export.
/// Done stores the recipe; nothing is written until then.
@MainActor
@Observable
final class PhotoEditorModel: Identifiable {

    enum Tool: String, CaseIterable, Identifiable {
        case looks
        case adjust
        case crop

        var id: String { rawValue }

        var title: String {
            switch self {
            case .looks: return "Looks"
            case .adjust: return "Adjust"
            case .crop: return "Crop"
            }
        }

        var systemImage: String {
            switch self {
            case .looks: return "camera.filters"
            case .adjust: return "dial.medium"
            case .crop: return "crop.rotate"
            }
        }
    }

    enum LoadState: Equatable {
        case loading
        case ready
        case failed(String)
    }

    /// Longest side of the working copy, in pixels.
    static let workingSize = 2560

    let id = UUID()
    let itemID: UUID
    let savedRecipe: PhotoEditRecipe

    private(set) var history: EditHistory<PhotoEditRecipe>
    private(set) var tool: Tool = .looks
    private(set) var isComparing = false
    private(set) var displayImage: CGImage?
    private(set) var loadState: LoadState = .loading
    var selectedAdjustment: PhotoAdjustment = .exposure
    /// The upright size of the original, in pixels.
    let sourceSize: EditSize

    private let library: PhotoLibrary
    private let looks: LooksStore
    private let entitlements: EntitlementStore

    @ObservationIgnored private var workingCopy: CIImage?
    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private var needsRender = false

    init(item: PhotoItem, library: PhotoLibrary, looks: LooksStore, entitlements: EntitlementStore) {
        itemID = item.id
        savedRecipe = item.recipe
        history = EditHistory(item.recipe)
        sourceSize = EditSize(width: Double(max(1, item.pixelWidth)), height: Double(max(1, item.pixelHeight)))
        self.library = library
        self.looks = looks
        self.entitlements = entitlements
    }

    var access: FeatureAccess { entitlements.access }
    var recipe: PhotoEditRecipe { history.current }
    var hasUnsavedChanges: Bool { recipe != savedRecipe }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var canvasSize: EditSize { recipe.canvasSize(source: sourceSize) }
    var outputSize: EditSize { recipe.outputSize(source: sourceSize) }

    /// The look as it will be applied (what the user's plan allows).
    var resolvedLook: ResolvedLook? {
        looks.resolve(access.sanitized(looks.library.validated(recipe.look)))
    }

    // MARK: Loading and rendering

    func load() async {
        guard workingCopy == nil, let item = library.item(withID: itemID) else {
            if library.item(withID: itemID) == nil {
                loadState = .failed("This photo is no longer in the library.")
            }
            return
        }
        let url = library.url(for: item)
        let size = Self.workingSize
        let image = await Task.detached(priority: .userInitiated) {
            PhotoRenderer.loadPreview(at: url, maxPixelSize: size)
        }.value
        guard let image else {
            loadState = .failed("The photo couldn't be opened. The file may have been removed.")
            return
        }
        workingCopy = image
        loadState = .ready
        scheduleRender()
    }

    /// Renders the working copy as it should look now. Changes made while a
    /// render runs are drawn by one more render, never a queue of them.
    private func scheduleRender() {
        needsRender = true
        guard renderTask == nil else { return }
        renderTask = Task { [weak self] in
            while true {
                guard let self, self.needsRender, let source = self.workingCopy else { break }
                self.needsRender = false
                let comparing = self.isComparing
                let recipe = comparing ? PhotoEditRecipe() : self.recipe
                let look = comparing ? nil : self.resolvedLook
                let showsCanvas = self.tool == .crop && !comparing
                let image = await Task.detached(priority: .userInitiated) {
                    let rendered = showsCanvas
                        ? PhotoRenderer.renderCanvas(source, recipe: recipe, look: look)
                        : PhotoRenderer.render(source, recipe: recipe, look: look)
                    return PhotoRenderer.makeCGImage(rendered)
                }.value
                self.displayImage = image
            }
            self?.renderTask = nil
        }
    }

    /// A small frame of the photo (with its framing, without a look) for
    /// the look thumbnails.
    func lookThumbnailSource() async -> CGImage? {
        guard let source = workingCopy else { return nil }
        var geometry = recipe
        geometry.look = .original
        return await Task.detached(priority: .userInitiated) {
            let longest = max(source.extent.width, source.extent.height)
            let scale = min(1, 360 / max(1, longest))
            let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return PhotoRenderer.makeCGImage(PhotoRenderer.render(small, recipe: geometry, look: nil))
        }.value
    }

    /// Re-renders after the saved looks change.
    func looksChanged() {
        scheduleRender()
    }

    // MARK: Tools and comparing

    func selectTool(_ newTool: Tool) {
        guard newTool != tool else { return }
        history.endMerging()
        tool = newTool
        scheduleRender()
    }

    func setComparing(_ comparing: Bool) {
        guard comparing != isComparing else { return }
        isComparing = comparing
        scheduleRender()
    }

    // MARK: History

    private func record(_ change: (inout PhotoEditRecipe) -> Void, mergeKey: String? = nil) {
        var updated = recipe
        change(&updated)
        guard updated != recipe else { return }
        history.record(updated, mergeKey: mergeKey)
        scheduleRender()
    }

    /// Ends a slider drag, so the next change is its own undo step.
    func endMerging() {
        history.endMerging()
    }

    func undo() {
        history.undo()
        scheduleRender()
    }

    func redo() {
        history.redo()
        scheduleRender()
    }

    /// Back to the untouched original (undoable until Done).
    func revertToOriginal() {
        record { $0 = PhotoEditRecipe() }
    }

    // MARK: Looks

    func setLook(_ selection: LookSelection) {
        let allowed = access.sanitized(looks.library.validated(selection))
        let current = recipe.look
        // An intensity or adjustment drag is one undo step.
        let key: String?
        if allowed.source == current.source, allowed.adjustments == current.adjustments {
            key = "look.intensity"
        } else if allowed.source == current.source {
            key = "look.adjustments"
        } else {
            key = nil
        }
        record({ $0.look = allowed }, mergeKey: key)
    }

    // MARK: Adjustments

    func isAvailable(_ adjustment: PhotoAdjustment) -> Bool {
        !adjustment.isAdvanced || access.isAvailable(.advancedPhotoEditing)
    }

    func value(of adjustment: PhotoAdjustment) -> Double {
        recipe.look.adjustments[keyPath: adjustment.keyPath]
    }

    func setValue(_ value: Double, for adjustment: PhotoAdjustment) {
        guard isAvailable(adjustment) else { return }
        record({ recipe in
            recipe.look.adjustments[keyPath: adjustment.keyPath] = value
            recipe.look.adjustments = recipe.look.adjustments.clamped()
        }, mergeKey: "adjust.\(adjustment.rawValue)")
    }

    func resetAdjustments() {
        record { $0.look.adjustments = LookAdjustments() }
    }

    // MARK: Geometry

    /// The crop's aspect ratio (width ÷ height), or nil when free.
    var cropRatio: Double? { recipe.aspect.ratio(original: canvasSize) }

    func rotateLeft() {
        record { $0.rotateCounterclockwise() }
    }

    func flipHorizontally() {
        record { $0.flipHorizontally() }
    }

    func flipVertically() {
        record { $0.flipVertically() }
    }

    /// Straightening as the user sees it: positive turns the picture clockwise.
    var straightenDegrees: Double { -recipe.straighten }

    func setStraighten(_ clockwiseDegrees: Double) {
        let rounded = (clockwiseDegrees * 10).rounded() / 10
        record({ $0.setStraighten(-rounded) }, mergeKey: "straighten")
    }

    func setAspect(_ aspect: CropAspect) {
        let source = sourceSize
        record { $0.setAspect(aspect, source: source) }
    }

    /// Moves or resizes the crop during a drag (one undo step per drag).
    func setCrop(_ rect: EditRect) {
        let source = sourceSize
        record({ $0.setCrop(rect, source: source) }, mergeKey: "crop")
    }

    func resetGeometry() {
        record { $0.resetGeometry() }
    }

    // MARK: Saving

    /// Stores the edits. The original file is never changed.
    func save() {
        guard let item = library.item(withID: itemID) else { return }
        library.updateRecipe(recipe, for: item)
        if resolvedLook != nil {
            looks.noteUsed(recipe.look)
        }
    }
}
