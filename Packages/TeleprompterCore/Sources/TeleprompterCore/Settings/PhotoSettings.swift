import Foundation

/// The file format photos are captured in.
public enum PhotoFormatOption: String, Codable, CaseIterable, Sendable {
    case heif
    case jpeg
    /// Bayer RAW (DNG), where the camera supports it.
    case raw
    /// Apple ProRAW (DNG), on supported Pro iPhones.
    case proRAW

    public var title: String {
        switch self {
        case .heif: return "HEIF"
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .proRAW: return "ProRAW"
        }
    }

    public var isRAW: Bool { self == .raw || self == .proRAW }
}

public enum FlashOption: String, Codable, CaseIterable, Sendable {
    case off
    case auto
    case on

    public var title: String { rawValue.capitalized }
}

/// White balance presets, with the colour temperature each locks to.
public enum WhiteBalanceOption: String, Codable, CaseIterable, Sendable {
    case auto
    case daylight
    case cloudy
    case shade
    case tungsten
    case fluorescent

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .daylight: return "Daylight"
        case .cloudy: return "Cloudy"
        case .shade: return "Shade"
        case .tungsten: return "Tungsten"
        case .fluorescent: return "Fluorescent"
        }
    }

    /// Kelvin for a locked preset; nil for auto.
    public var kelvin: Double? {
        switch self {
        case .auto: return nil
        case .daylight: return 5500
        case .cloudy: return 6500
        case .shade: return 7500
        case .tungsten: return 3200
        case .fluorescent: return 4000
        }
    }
}

public enum PhotoTimerOption: Int, Codable, CaseIterable, Sendable {
    case off = 0
    case three = 3
    case ten = 10

    public var seconds: Int { rawValue }
    public var title: String { self == .off ? "Off" : "\(rawValue)s" }
}

/// Frame shapes offered in the photo camera. The long side follows the
/// way the phone is held.
public enum CameraAspect: String, Codable, CaseIterable, Sendable {
    /// The full sensor (4:3).
    case standard
    case square
    case wide
    case cinema

    public var title: String {
        switch self {
        case .standard: return "4:3"
        case .square: return "1:1"
        case .wide: return "16:9"
        case .cinema: return "2.39:1"
        }
    }

    /// The crop to apply to a photo taken upright (`portrait`) or sideways.
    public func cropAspect(portrait: Bool) -> CropAspect {
        switch self {
        case .standard: return portrait ? .portrait3x4 : .landscape4x3
        case .square: return .square
        case .wide: return portrait ? .portrait9x16 : .landscape16x9
        case .cinema: return portrait ? .portraitCinemascope : .cinemascope
        }
    }

    /// True when photos need a crop (the sensor itself is 4:3).
    public var cropsSensor: Bool { self != .standard }
}

/// How photos are taken and saved.
public struct PhotoSettings: Codable, Equatable, Sendable {
    public var camera: CameraPositionOption = .back
    public var format: PhotoFormatOption = .heif
    public var flash: FlashOption = .off
    public var timer: PhotoTimerOption = .off
    public var whiteBalance: WhiteBalanceOption = .auto
    public var aspect: CameraAspect = .standard
    public var showsGrid = true
    public var showsLevel = true
    public var saveToPhotosAutomatically = true
    /// The colour look applied to new photos (separate from video's).
    public var look = LookSelection()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PhotoSettings()
        camera = c.decode(.camera, default: d.camera)
        format = c.decode(.format, default: d.format)
        flash = c.decode(.flash, default: d.flash)
        timer = c.decode(.timer, default: d.timer)
        whiteBalance = c.decode(.whiteBalance, default: d.whiteBalance)
        aspect = c.decode(.aspect, default: d.aspect)
        showsGrid = c.decode(.showsGrid, default: d.showsGrid)
        showsLevel = c.decode(.showsLevel, default: d.showsLevel)
        saveToPhotosAutomatically = c.decode(.saveToPhotosAutomatically, default: d.saveToPhotosAutomatically)
        look = c.decode(.look, default: d.look)
    }
}

/// The camera's level indicator, read from the gravity vector in the
/// device's frame (x to the right of the screen, y towards its top, z out of
/// the screen), as Core Motion reports it.
public struct DeviceLevel: Equatable, Sendable {
    /// Within this many degrees the picture counts as level.
    public static let tolerance = 1.0
    /// Below this much gravity in the screen's plane the phone is lying
    /// (nearly) flat and there is no horizon to show.
    static let minimumInPlaneGravity = 0.35

    /// How far the phone is turned from upright portrait, clockwise as the
    /// user sees it, in −180...180 (90 is sideways with the top to the right).
    public let rollDegrees: Double

    public init?(gravityX x: Double, gravityY y: Double, gravityZ z: Double) {
        guard (x * x + y * y).squareRoot() >= Self.minimumInPlaneGravity else { return nil }
        rollDegrees = atan2(x, -y) * 180 / .pi
    }

    /// The tilt from the nearest level orientation (portrait, either
    /// landscape, or upside down), in −45...45.
    public var tiltDegrees: Double {
        rollDegrees - (rollDegrees / 90).rounded() * 90
    }

    /// Whether the phone is held sideways.
    public var isLandscape: Bool {
        let quarter = Int((rollDegrees / 90).rounded())
        return quarter % 2 != 0
    }

    public var isLevel: Bool { abs(tiltDegrees) <= Self.tolerance }

    /// How far to turn a horizontal line on screen (clockwise, in
    /// −180...180) so it lies along the real horizon.
    /// - Parameter interfaceRollDegrees: The roll at which the interface is
    ///   upright: 0 in portrait, 90 in landscape with the top of the phone
    ///   to the right (home side on the left), −90 the other way, 180
    ///   upside down.
    public func horizonAngle(interfaceRollDegrees: Double) -> Double {
        var angle = -(rollDegrees - interfaceRollDegrees)
        angle = angle.truncatingRemainder(dividingBy: 360)
        if angle > 180 { angle -= 360 }
        if angle <= -180 { angle += 360 }
        return angle
    }
}
