import Foundation

// MARK: - Options

public enum TextAlignmentOption: String, Codable, CaseIterable, Sendable {
    case leading
    case center

    public var title: String {
        switch self {
        case .leading: return "Left"
        case .center: return "Center"
        }
    }
}

public enum FontWeightOption: String, Codable, CaseIterable, Sendable {
    case regular
    case medium
    case semibold
    case bold

    public var title: String { rawValue.capitalized }
}

public enum ScrollMode: String, Codable, CaseIterable, Sendable {
    /// Constant-speed scrolling at the configured words per minute.
    case automatic
    /// Scrolling follows the speaker using on-device speech recognition.
    case voice

    public var title: String {
        switch self {
        case .automatic: return "Auto Scroll"
        case .voice: return "Voice Follow"
        }
    }
}

public enum CountdownOption: Int, Codable, CaseIterable, Sendable {
    case off = 0
    case three = 3
    case five = 5
    case ten = 10

    public var seconds: Int { rawValue }
    public var title: String { self == .off ? "Off" : "\(rawValue)s" }
}

public enum CameraPositionOption: String, Codable, CaseIterable, Sendable {
    case front
    case back

    public var title: String { self == .front ? "Front" : "Back" }
    public var toggled: CameraPositionOption { self == .front ? .back : .front }
}

public enum VideoResolution: String, Codable, CaseIterable, Sendable, Comparable {
    case hd720
    case hd1080
    case uhd4K

    /// Dimensions in the sensor's native (landscape) orientation.
    public var width: Int {
        switch self {
        case .hd720: return 1280
        case .hd1080: return 1920
        case .uhd4K: return 3840
        }
    }

    public var height: Int {
        switch self {
        case .hd720: return 720
        case .hd1080: return 1080
        case .uhd4K: return 2160
        }
    }

    public var title: String {
        switch self {
        case .hd720: return "720p HD"
        case .hd1080: return "1080p HD"
        case .uhd4K: return "4K"
        }
    }

    /// For compact controls: "720p", "1080p", "4K".
    public var shortTitle: String {
        switch self {
        case .hd720: return "720p"
        case .hd1080: return "1080p"
        case .uhd4K: return "4K"
        }
    }

    private var order: Int {
        switch self {
        case .hd720: return 0
        case .hd1080: return 1
        case .uhd4K: return 2
        }
    }

    public static func < (lhs: VideoResolution, rhs: VideoResolution) -> Bool { lhs.order < rhs.order }
}

public enum FrameRateOption: Int, Codable, CaseIterable, Sendable {
    /// The cinema standard.
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    public var framesPerSecond: Int { rawValue }
    public var title: String { "\(rawValue) fps" }
}

public enum VideoCodecOption: String, Codable, CaseIterable, Sendable {
    /// HEVC (H.265): about half the file size at the same quality.
    case hevc
    /// H.264: plays everywhere, including older devices and editors.
    case h264

    public var title: String {
        switch self {
        case .hevc: return "High Efficiency (HEVC)"
        case .h264: return "Most Compatible (H.264)"
        }
    }
}

/// Typeface family for the teleprompter text.
public enum FontDesignOption: String, Codable, CaseIterable, Sendable {
    case standard
    case rounded
    case serif
    case monospaced

    public var title: String {
        switch self {
        case .standard: return "Default"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Mono"
        }
    }
}

/// Where the prompter sits over the camera preview. Top keeps your eyes
/// closest to the front camera.
public enum PrompterPlacement: String, Codable, CaseIterable, Sendable {
    case top
    case center
    case bottom

    public var title: String {
        switch self {
        case .top: return "Top"
        case .center: return "Middle"
        case .bottom: return "Bottom"
        }
    }
}

public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var title: String { rawValue.capitalized }
}

// MARK: - Settings

/// How the teleprompter text looks and moves.
public struct TeleprompterSettings: Codable, Equatable, Sendable {
    public static let wordsPerMinuteRange: ClosedRange<Double> = 60...260
    public static let fontSizeRange: ClosedRange<Double> = 18...96
    public static let lineSpacingRange: ClosedRange<Double> = 1.0...2.2
    public static let readingLineRange: ClosedRange<Double> = 0.1...0.6
    public static let textWidthRange: ClosedRange<Double> = 0.5...1.0
    public static let prompterHeightRange: ClosedRange<Double> = 0.3...1.0

    public var wordsPerMinute: Double = ScriptStatistics.defaultWordsPerMinute
    public var fontSize: Double = 36
    public var fontWeight: FontWeightOption = .semibold
    public var fontDesign: FontDesignOption = .standard
    /// Line height as a multiple of the font's natural line height.
    public var lineSpacing: Double = 1.35
    public var textColor: RGBAColor = .white
    public var backgroundColor: RGBAColor = .black
    /// Opacity of the background behind the text when drawn over the camera.
    public var backgroundOpacity: Double = 0.55
    public var alignment: TextAlignmentOption = .center
    public var mirrorHorizontally = false
    public var mirrorVertically = false
    /// Vertical position of the reading line, as a fraction of the prompter's
    /// height from the top. Lower values keep your eyes close to the lens.
    public var readingLinePosition: Double = 0.25
    public var highlightReadingPosition = true
    /// Width of the text column as a fraction of the screen width. A narrower
    /// column keeps your eyes closer to the lens.
    public var textWidthFraction: Double = 0.9
    /// In camera mode, the portion of the screen (from the lens edge)
    /// covered by the prompter.
    public var prompterHeightFraction: Double = 0.5
    /// In camera mode, where the prompter window sits.
    public var placement: PrompterPlacement = .top
    public var scrollMode: ScrollMode = .automatic
    public var countdown: CountdownOption = .three
    /// Speech recognition language; nil uses the device language.
    public var speechLocaleIdentifier: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TeleprompterSettings()
        wordsPerMinute = c.decode(.wordsPerMinute, default: d.wordsPerMinute).clamped(to: Self.wordsPerMinuteRange)
        fontSize = c.decode(.fontSize, default: d.fontSize).clamped(to: Self.fontSizeRange)
        fontWeight = c.decode(.fontWeight, default: d.fontWeight)
        fontDesign = c.decode(.fontDesign, default: d.fontDesign)
        lineSpacing = c.decode(.lineSpacing, default: d.lineSpacing).clamped(to: Self.lineSpacingRange)
        textColor = c.decode(.textColor, default: d.textColor)
        backgroundColor = c.decode(.backgroundColor, default: d.backgroundColor)
        backgroundOpacity = c.decode(.backgroundOpacity, default: d.backgroundOpacity).clamped(to: 0...1)
        alignment = c.decode(.alignment, default: d.alignment)
        mirrorHorizontally = c.decode(.mirrorHorizontally, default: d.mirrorHorizontally)
        mirrorVertically = c.decode(.mirrorVertically, default: d.mirrorVertically)
        readingLinePosition = c.decode(.readingLinePosition, default: d.readingLinePosition).clamped(to: Self.readingLineRange)
        highlightReadingPosition = c.decode(.highlightReadingPosition, default: d.highlightReadingPosition)
        textWidthFraction = c.decode(.textWidthFraction, default: d.textWidthFraction).clamped(to: Self.textWidthRange)
        prompterHeightFraction = c.decode(.prompterHeightFraction, default: d.prompterHeightFraction).clamped(to: Self.prompterHeightRange)
        placement = c.decode(.placement, default: d.placement)
        scrollMode = c.decode(.scrollMode, default: d.scrollMode)
        countdown = c.decode(.countdown, default: d.countdown)
        speechLocaleIdentifier = c.decode(.speechLocaleIdentifier, default: d.speechLocaleIdentifier)
    }
}

/// How videos are captured and saved.
public struct RecordingSettings: Codable, Equatable, Sendable {
    public var camera: CameraPositionOption = .front
    public var resolution: VideoResolution = .hd1080
    public var frameRate: FrameRateOption = .fps30
    public var codec: VideoCodecOption = .hevc
    public var saveToPhotosAutomatically = true
    public var stabilization = true
    /// Rule-of-thirds grid over the video preview.
    public var showsGrid = false
    /// Horizon level over the video preview.
    public var showsLevel = false
    /// A framing shape over the video preview (on screen only).
    public var frameGuide: VideoFrameGuide = .off

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RecordingSettings()
        camera = c.decode(.camera, default: d.camera)
        resolution = c.decode(.resolution, default: d.resolution)
        frameRate = c.decode(.frameRate, default: d.frameRate)
        codec = c.decode(.codec, default: d.codec)
        saveToPhotosAutomatically = c.decode(.saveToPhotosAutomatically, default: d.saveToPhotosAutomatically)
        stabilization = c.decode(.stabilization, default: d.stabilization)
        showsGrid = c.decode(.showsGrid, default: d.showsGrid)
        showsLevel = c.decode(.showsLevel, default: d.showsLevel)
        frameGuide = c.decode(.frameGuide, default: d.frameGuide)
    }
}

/// Everything the app persists outside the script database.
public struct AppPreferences: Codable, Equatable, Sendable {
    public var teleprompter = TeleprompterSettings()
    public var recording = RecordingSettings()
    public var photo = PhotoSettings()
    public var appearance: AppearancePreference = .system
    /// The colour look applied when recording.
    public var look = LookSelection()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppPreferences()
        teleprompter = c.decode(.teleprompter, default: d.teleprompter)
        recording = c.decode(.recording, default: d.recording)
        photo = c.decode(.photo, default: d.photo)
        appearance = c.decode(.appearance, default: d.appearance)
        look = c.decode(.look, default: d.look)
    }

    /// Decodes stored preferences, falling back to defaults for anything
    /// missing or unreadable so an app update never wipes a user's settings.
    public static func decode(from data: Data?) -> AppPreferences {
        guard let data else { return AppPreferences() }
        return (try? JSONDecoder().decode(AppPreferences.self, from: data)) ?? AppPreferences()
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }
}

// MARK: - Helpers

extension KeyedDecodingContainer {
    /// Decodes a value, returning `defaultValue` when the key is missing or
    /// its value cannot be decoded (e.g. an enum case removed in an update).
    func decode<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        if let value = try? decodeIfPresent(T.self, forKey: key) { return value }
        return defaultValue
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
