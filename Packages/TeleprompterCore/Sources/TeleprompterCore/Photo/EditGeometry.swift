import Foundation

/// A size in pixels.
public struct EditSize: Codable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var aspectRatio: Double { height > 0 ? width / height : 1 }
    public var swapped: EditSize { EditSize(width: height, height: width) }
}

public struct EditPoint: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A rectangle in normalised coordinates (0...1), origin at the top left,
/// y pointing down, as the user sees the picture.
public struct EditRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = EditRect(x: 0, y: 0, width: 1, height: 1)

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var center: EditPoint { EditPoint(x: x + width / 2, y: y + height / 2) }

    public var isFull: Bool {
        abs(x) < 1e-9 && abs(y) < 1e-9 && abs(width - 1) < 1e-9 && abs(height - 1) < 1e-9
    }

    /// Kept inside the unit square with at least `minimum` width and height.
    public func clamped(minimum: Double = 0.02) -> EditRect {
        let w = width.clamped(to: minimum...1)
        let h = height.clamped(to: minimum...1)
        return EditRect(x: x.clamped(to: 0...(1 - w)), y: y.clamped(to: 0...(1 - h)), width: w, height: h)
    }

    public func isApproximatelyEqual(to other: EditRect, tolerance: Double = 1e-6) -> Bool {
        abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

/// A 2D affine transform with Core Graphics' conventions:
/// x' = a·x + c·y + tx, y' = b·x + d·y + ty.
public struct AffineMap: Equatable, Sendable {
    public var a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double

    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }

    public static let identity = AffineMap(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    public static func translation(_ x: Double, _ y: Double) -> AffineMap {
        AffineMap(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)
    }

    public static func scale(_ x: Double, _ y: Double) -> AffineMap {
        AffineMap(a: x, b: 0, c: 0, d: y, tx: 0, ty: 0)
    }

    /// Counterclockwise rotation (in a y-up coordinate system) by radians.
    public static func rotation(_ angle: Double) -> AffineMap {
        AffineMap(a: cos(angle), b: sin(angle), c: -sin(angle), d: cos(angle), tx: 0, ty: 0)
    }

    /// This transform followed by `next`.
    public func then(_ next: AffineMap) -> AffineMap {
        AffineMap(
            a: a * next.a + b * next.c,
            b: a * next.b + b * next.d,
            c: c * next.a + d * next.c,
            d: c * next.b + d * next.d,
            tx: tx * next.a + ty * next.c + next.tx,
            ty: tx * next.b + ty * next.d + next.ty
        )
    }

    public func apply(_ p: EditPoint) -> EditPoint {
        EditPoint(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty)
    }

    public var inverted: AffineMap? {
        let det = a * d - b * c
        guard abs(det) > 1e-12 else { return nil }
        let ia = d / det, ib = -b / det, ic = -c / det, id = a / det
        return AffineMap(a: ia, b: ib, c: ic, d: id, tx: -(tx * ia + ty * ic), ty: -(tx * ib + ty * id))
    }

    public func isApproximatelyEqual(to other: AffineMap, tolerance: Double = 1e-6) -> Bool {
        abs(a - other.a) <= tolerance && abs(b - other.b) <= tolerance && abs(c - other.c) <= tolerance
            && abs(d - other.d) <= tolerance && abs(tx - other.tx) <= tolerance && abs(ty - other.ty) <= tolerance
    }
}

/// Crop aspect ratios offered by the camera and the photo editor.
public enum CropAspect: String, Codable, CaseIterable, Sendable {
    case free
    case original
    case square
    case portrait4x5
    case portrait3x4
    case portrait2x3
    case portrait9x16
    case landscape5x4
    case landscape4x3
    case landscape3x2
    case landscape16x9
    case cinemascope
    case portraitCinemascope

    public var title: String {
        switch self {
        case .free: return "Free"
        case .original: return "Original"
        case .square: return "1:1"
        case .portrait4x5: return "4:5"
        case .portrait3x4: return "3:4"
        case .portrait2x3: return "2:3"
        case .portrait9x16: return "9:16"
        case .landscape5x4: return "5:4"
        case .landscape4x3: return "4:3"
        case .landscape3x2: return "3:2"
        case .landscape16x9: return "16:9"
        case .cinemascope: return "2.39:1"
        case .portraitCinemascope: return "1:2.39"
        }
    }

    /// Width divided by height, or nil when the crop is free. `original` is
    /// the ratio of the picture as rotated.
    public func ratio(original: EditSize) -> Double? {
        switch self {
        case .free: return nil
        case .original: return original.aspectRatio
        case .square: return 1
        case .portrait4x5: return 4.0 / 5.0
        case .portrait3x4: return 3.0 / 4.0
        case .portrait2x3: return 2.0 / 3.0
        case .portrait9x16: return 9.0 / 16.0
        case .landscape5x4: return 5.0 / 4.0
        case .landscape4x3: return 4.0 / 3.0
        case .landscape3x2: return 3.0 / 2.0
        case .landscape16x9: return 16.0 / 9.0
        case .cinemascope: return 2.39
        case .portraitCinemascope: return 1 / 2.39
        }
    }

    /// The same shape turned 90°.
    public var rotated: CropAspect {
        switch self {
        case .free, .original, .square: return self
        case .portrait4x5: return .landscape5x4
        case .landscape5x4: return .portrait4x5
        case .portrait3x4: return .landscape4x3
        case .landscape4x3: return .portrait3x4
        case .portrait2x3: return .landscape3x2
        case .landscape3x2: return .portrait2x3
        case .portrait9x16: return .landscape16x9
        case .landscape16x9: return .portrait9x16
        case .cinemascope: return .portraitCinemascope
        case .portraitCinemascope: return .cinemascope
        }
    }
}

/// Crop rectangle maths shared by the camera and the photo editor.
public enum CropGeometry {

    public enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    /// The largest rectangle with pixel aspect `ratio` that fits the
    /// canvas, centred on `center` where possible.
    public static func fitted(ratio: Double?, canvas: EditSize, center: EditPoint = EditPoint(x: 0.5, y: 0.5)) -> EditRect {
        guard let ratio, ratio > 0, canvas.width > 0, canvas.height > 0 else { return .full }
        var width = 1.0
        var height = 1.0
        if canvas.aspectRatio > ratio {
            width = ratio * canvas.height / canvas.width
        } else {
            height = canvas.width / ratio / canvas.height
        }
        let rect = EditRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        return rect.clamped(minimum: 0)
    }

    /// `rect` reshaped to `ratio` around its centre, as large as possible
    /// without growing beyond its larger side or leaving the canvas.
    public static func conformed(_ rect: EditRect, ratio: Double?, canvas: EditSize) -> EditRect {
        guard let ratio, ratio > 0 else { return rect.clamped(minimum: 0) }
        let full = fitted(ratio: ratio, canvas: canvas, center: rect.center)
        // Keep roughly the same size as the old crop (by area), but no larger than fits.
        let oldArea = rect.width * canvas.width * rect.height * canvas.height
        let fullArea = full.width * canvas.width * full.height * canvas.height
        guard fullArea > 0 else { return full }
        let scale = min(1, (oldArea / fullArea).squareRoot())
        let width = full.width * scale
        let height = full.height * scale
        return EditRect(x: rect.center.x - width / 2, y: rect.center.y - height / 2, width: width, height: height).clamped(minimum: 0)
    }

    /// The crop after dragging one corner to `point`, keeping the opposite
    /// corner fixed, the pixel aspect `ratio` (if any) and a minimum size.
    public static func resized(_ rect: EditRect, corner: Corner, to point: EditPoint, ratio: Double?, canvas: EditSize, minimum: Double = 0.05) -> EditRect {
        let anchorX = (corner == .topLeft || corner == .bottomLeft) ? rect.maxX : rect.x
        let anchorY = (corner == .topLeft || corner == .topRight) ? rect.maxY : rect.y
        let growsRight = !(corner == .topLeft || corner == .bottomLeft)
        let growsDown = !(corner == .topLeft || corner == .topRight)

        let availableWidth = growsRight ? 1 - anchorX : anchorX
        let availableHeight = growsDown ? 1 - anchorY : anchorY
        var width = (growsRight ? point.x - anchorX : anchorX - point.x).clamped(to: minimum...max(minimum, availableWidth))
        var height = (growsDown ? point.y - anchorY : anchorY - point.y).clamped(to: minimum...max(minimum, availableHeight))

        if let ratio, ratio > 0, canvas.width > 0, canvas.height > 0 {
            // Follow whichever side was dragged further, then fit.
            let pixelWidth = width * canvas.width
            let pixelHeight = height * canvas.height
            if pixelWidth / pixelHeight > ratio {
                height = pixelWidth / ratio / canvas.height
            } else {
                width = pixelHeight * ratio / canvas.width
            }
            let shrink = min(1, availableWidth / width, availableHeight / height)
            width *= shrink
            height *= shrink
            let minimumScale = max(minimum / width, minimum / height, 1)
            if minimumScale > 1 {
                width *= minimumScale
                height *= minimumScale
            }
        }

        let x = growsRight ? anchorX : anchorX - width
        let y = growsDown ? anchorY : anchorY - height
        return EditRect(x: x, y: y, width: width, height: height).clamped(minimum: 0)
    }

    /// The crop moved by an offset, kept inside the canvas.
    public static func moved(_ rect: EditRect, by dx: Double, _ dy: Double) -> EditRect {
        EditRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height).clamped(minimum: 0)
    }

    /// How much a picture must be enlarged so that, rotated by `degrees`
    /// about its centre, it still covers its own frame (no empty corners).
    public static func straightenScale(degrees: Double, canvas: EditSize) -> Double {
        guard canvas.width > 0, canvas.height > 0 else { return 1 }
        let angle = abs(degrees) * .pi / 180
        let longToShort = max(canvas.width / canvas.height, canvas.height / canvas.width)
        return cos(angle) + longToShort * sin(angle)
    }
}
