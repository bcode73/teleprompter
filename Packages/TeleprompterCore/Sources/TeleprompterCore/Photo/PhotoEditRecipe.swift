import Foundation

/// Every edit made to a photo, stored separately from the original file so
/// editing is non-destructive: the original is never changed, and the
/// recipe can be reopened, adjusted or reset at any time.
///
/// Geometry is applied in this order, each step on what the user sees:
/// quarter turns, flips, straightening (with automatic enlargement so no
/// empty corners appear), then the crop. The look (preset, LUT, adjustments
/// and intensity) is applied to the cropped picture.
public struct PhotoEditRecipe: Codable, Equatable, Sendable {
    public static let straightenRange: ClosedRange<Double> = -45...45

    public var look: LookSelection = .original
    /// Clockwise quarter turns, 0...3.
    public private(set) var quarterTurns = 0
    public private(set) var flipHorizontal = false
    public private(set) var flipVertical = false
    /// Degrees; positive turns the picture counterclockwise.
    public private(set) var straighten: Double = 0
    /// The kept part of the rotated, flipped and straightened picture.
    public private(set) var crop = EditRect.full
    public private(set) var aspect = CropAspect.free

    public init(look: LookSelection = .original) {
        self.look = look
    }

    // MARK: State

    public var hasGeometryEdits: Bool {
        quarterTurns != 0 || flipHorizontal || flipVertical || straighten != 0 || !crop.isFull
    }

    public var isUnedited: Bool {
        !hasGeometryEdits && look.source == .original && look.adjustments.isZero
    }

    /// The size of the picture after turns and flips, before cropping.
    public func canvasSize(source: EditSize) -> EditSize {
        quarterTurns % 2 == 0 ? source : source.swapped
    }

    /// The pixel size of the finished photo.
    public func outputSize(source: EditSize) -> EditSize {
        let canvas = canvasSize(source: source)
        return EditSize(
            width: max(1, (crop.width * canvas.width).rounded()),
            height: max(1, (crop.height * canvas.height).rounded())
        )
    }

    // MARK: Editing operations (each acts on the picture as shown)

    public mutating func rotateClockwise() {
        quarterTurns = (quarterTurns + 1) % 4
        // A flip before the turn becomes the other flip after it.
        swap(&flipHorizontal, &flipVertical)
        crop = EditRect(x: 1 - crop.maxY, y: crop.x, width: crop.height, height: crop.width)
        rotateAspect()
    }

    public mutating func rotateCounterclockwise() {
        quarterTurns = (quarterTurns + 3) % 4
        swap(&flipHorizontal, &flipVertical)
        crop = EditRect(x: crop.y, y: 1 - crop.maxX, width: crop.height, height: crop.width)
        rotateAspect()
    }

    public mutating func flipHorizontally() {
        flipHorizontal.toggle()
        straighten = -straighten
        crop = EditRect(x: 1 - crop.maxX, y: crop.y, width: crop.width, height: crop.height)
    }

    public mutating func flipVertically() {
        flipVertical.toggle()
        straighten = -straighten
        crop = EditRect(x: crop.x, y: 1 - crop.maxY, width: crop.width, height: crop.height)
    }

    public mutating func setStraighten(_ degrees: Double) {
        straighten = degrees.clamped(to: Self.straightenRange)
    }

    /// Sets a crop rectangle, conformed to the current aspect ratio.
    public mutating func setCrop(_ rect: EditRect, source: EditSize) {
        let canvas = canvasSize(source: source)
        if let ratio = aspect.ratio(original: canvas) {
            crop = CropGeometry.conformed(rect, ratio: ratio, canvas: canvas)
        } else {
            crop = rect.clamped()
        }
    }

    /// Chooses an aspect ratio and reshapes the crop to it, as large as fits.
    public mutating func setAspect(_ newAspect: CropAspect, source: EditSize) {
        aspect = newAspect
        let canvas = canvasSize(source: source)
        if let ratio = newAspect.ratio(original: canvas) {
            crop = CropGeometry.fitted(ratio: ratio, canvas: canvas, center: crop.center)
        }
    }

    public mutating func resetGeometry() {
        quarterTurns = 0
        flipHorizontal = false
        flipVertical = false
        straighten = 0
        crop = .full
        aspect = .free
    }

    private mutating func rotateAspect() {
        aspect = aspect.rotated
    }

    // MARK: Rendering geometry

    /// Maps the upright source picture (pixel coordinates with the origin at
    /// the bottom left and y up, as in Core Image) to the canvas: turned,
    /// flipped and straightened, still at canvas size.
    public func canvasTransform(source: EditSize) -> AffineMap {
        var map = AffineMap.identity
        var size = source
        for _ in 0..<quarterTurns {
            // Clockwise as seen: (x, y) → (y, width − x).
            map = map.then(AffineMap(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width))
            size = size.swapped
        }
        if flipHorizontal {
            map = map.then(AffineMap(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0))
        }
        if flipVertical {
            map = map.then(AffineMap(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
        }
        if straighten != 0 {
            let scale = CropGeometry.straightenScale(degrees: straighten, canvas: size)
            let cx = size.width / 2, cy = size.height / 2
            map = map
                .then(.translation(-cx, -cy))
                .then(.scale(scale, scale))
                .then(.rotation(straighten * .pi / 180))
                .then(.translation(cx, cy))
        }
        return map
    }

    /// The crop in canvas pixel coordinates (origin bottom left, y up).
    public func cropRectInCanvas(source: EditSize) -> (x: Double, y: Double, width: Double, height: Double) {
        let canvas = canvasSize(source: source)
        let output = outputSize(source: source)
        let x = (crop.x * canvas.width).rounded()
        let y = ((1 - crop.maxY) * canvas.height).rounded()
        return (min(x, canvas.width - output.width), max(0, min(y, canvas.height - output.height)), output.width, output.height)
    }

    /// Maps the upright source picture to the finished photo, whose pixels
    /// span (0, 0) to `outputSize(source:)`.
    public func outputTransform(source: EditSize) -> AffineMap {
        let crop = cropRectInCanvas(source: source)
        return canvasTransform(source: source).then(.translation(-crop.x, -crop.y))
    }

    // MARK: Coding

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        look = c.decode(.look, default: LookSelection.original)
        quarterTurns = ((c.decode(.quarterTurns, default: 0) % 4) + 4) % 4
        flipHorizontal = c.decode(.flipHorizontal, default: false)
        flipVertical = c.decode(.flipVertical, default: false)
        straighten = c.decode(.straighten, default: 0.0).clamped(to: Self.straightenRange)
        crop = c.decode(.crop, default: EditRect.full).clamped()
        aspect = c.decode(.aspect, default: CropAspect.free)
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public static func decode(from data: Data?) -> PhotoEditRecipe? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(PhotoEditRecipe.self, from: data)
    }
}
