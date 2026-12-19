import Foundation

public enum PresetCollection: String, Codable, CaseIterable, Sendable {
    case cinematic
    case industrial
    case social

    public var title: String {
        switch self {
        case .cinematic: return "Cinematic"
        case .industrial: return "Industrial"
        case .social: return "Social Media"
        }
    }
}

/// A named colour grade from the built-in library.
public struct LookPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let collection: PresetCollection
    /// One line describing the look, for accessibility and the picker.
    public let summary: String
    public let grade: ColorGrade
    /// Included in the free tier.
    public let isFree: Bool

    init(_ id: String, _ name: String, _ collection: PresetCollection, free: Bool = false, _ summary: String, _ configure: (inout ColorGrade) -> Void) {
        self.id = id
        self.name = name
        self.collection = collection
        self.summary = summary
        self.isFree = free
        var grade = ColorGrade()
        configure(&grade)
        self.grade = grade.clamped()
    }
}

/// The built-in preset library. Every preset has its own grade; tests
/// check that no two presets look alike.
public enum PresetCatalog {

    public static func preset(withID id: String) -> LookPreset? {
        byID[id]
    }

    public static func presets(in collection: PresetCollection) -> [LookPreset] {
        all.filter { $0.collection == collection }
    }

    public static var freePresets: [LookPreset] { all.filter(\.isFree) }

    private static let byID: [String: LookPreset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static let all: [LookPreset] = cinematic + industrial + social

    // MARK: - Cinematic

    static let cinematic: [LookPreset] = [
        LookPreset("cinematic.tealOrange", "Cinematic Teal & Orange", .cinematic, "Teal shadows, warm skin, blockbuster contrast") { g in
            g.contrast = 0.35
            g.highlights = -0.2
            g.shadows = -0.1
            g.saturation = 0.1
            g.temperature = 0.05
            g.shadowBalance = RGBVector(-0.06, 0.015, 0.08)
            g.highlightBalance = RGBVector(0.07, 0.025, -0.05)
            g.vignette = 0.25
        },
        LookPreset("cinematic.hollywoodWarm", "Hollywood Warm", .cinematic, "Rich, warm and glowing") { g in
            g.temperature = 0.35
            g.tint = 0.05
            g.contrast = 0.25
            g.highlights = -0.25
            g.saturation = 0.08
            g.shadowBalance = RGBVector(0.02, 0.005, -0.02)
            g.highlightBalance = RGBVector(0.05, 0.03, -0.02)
            g.glow = 0.15
            g.vignette = 0.2
        },
        LookPreset("cinematic.moodyShadows", "Moody Shadows", .cinematic, "Dark, muted and dramatic") { g in
            g.exposure = -0.3
            g.contrast = 0.4
            g.shadows = -0.35
            g.highlights = -0.2
            g.gamma = 0.92
            g.saturation = -0.25
            g.shadowBalance = RGBVector(-0.01, 0.01, 0.04)
            g.fade = 0.1
            g.vignette = 0.45
        },
        LookPreset("cinematic.goldenHour", "Golden Hour", .cinematic, "Late-afternoon sun") { g in
            g.exposure = 0.1
            g.temperature = 0.55
            g.tint = 0.08
            g.contrast = 0.1
            g.saturation = 0.15
            g.vibrance = 0.2
            g.midtoneBalance = RGBVector(0.03, 0.01, -0.03)
            g.highlightBalance = RGBVector(0.08, 0.04, -0.04)
            g.glow = 0.25
        },
        LookPreset("cinematic.softFilm", "Soft Film", .cinematic, "Low contrast, gentle glow and grain") { g in
            g.contrast = -0.2
            g.highlights = -0.3
            g.fade = 0.35
            g.saturation = -0.15
            g.temperature = 0.08
            g.shadowBalance = RGBVector(0, 0.015, 0.02)
            g.glow = 0.3
            g.grain = 0.2
        },
        LookPreset("cinematic.vintage35", "Vintage 35mm", .cinematic, "Faded colour film with heavy grain") { g in
            g.contrast = 0.15
            g.gamma = 0.95
            g.fade = 0.4
            g.saturation = -0.3
            g.temperature = 0.25
            g.tint = -0.05
            g.shadowBalance = RGBVector(-0.01, 0.03, 0)
            g.highlightBalance = RGBVector(0.05, 0.03, -0.05)
            g.grain = 0.45
            g.vignette = 0.4
        },
        LookPreset("cinematic.noir", "Noir Black & White", .cinematic, "High-contrast black and white") { g in
            g.monochrome = true
            g.monochromeMix = RGBVector(0.35, 0.55, 0.1)
            g.contrast = 0.55
            g.shadows = -0.25
            g.highlights = 0.1
            g.vignette = 0.5
            g.grain = 0.3
            g.sharpness = 0.3
        },
        LookPreset("cinematic.naturalSkin", "Natural Skin", .cinematic, free: true, "Flattering, true-to-life skin tones") { g in
            g.exposure = 0.08
            g.temperature = 0.2
            g.tint = 0.06
            g.contrast = 0.05
            g.highlights = -0.2
            g.shadows = 0.15
            g.saturation = -0.1
            g.vibrance = 0.2
            g.midtoneBalance = RGBVector(0.025, 0.01, -0.015)
            g.sharpness = 0.1
        },
        LookPreset("cinematic.cleanStudio", "Clean Studio", .cinematic, free: true, "Bright, crisp and neutral") { g in
            g.exposure = 0.2
            g.gamma = 1.05
            g.contrast = 0.15
            g.shadows = 0.2
            g.highlights = -0.1
            g.saturation = 0.05
            g.vibrance = 0.1
            g.temperature = -0.12
            g.sharpness = 0.25
        },
        LookPreset("cinematic.cool", "Cinematic Cool", .cinematic, "Cool blue tones with depth") { g in
            g.temperature = -0.35
            g.tint = -0.03
            g.contrast = 0.3
            g.highlights = -0.2
            g.saturation = -0.1
            g.shadowBalance = RGBVector(-0.03, 0, 0.06)
            g.highlightBalance = RGBVector(0, 0.02, 0.04)
            g.vignette = 0.3
        },
    ]

    // MARK: - Industrial

    static let industrial: [LookPreset] = [
        LookPreset("industrial.grit", "Industrial Grit", .industrial, "Gritty texture, crushed colour") { g in
            g.contrast = 0.5
            g.shadows = -0.2
            g.highlights = -0.25
            g.saturation = -0.45
            g.temperature = 0.05
            g.midtoneBalance = RGBVector(0.02, 0.01, -0.02)
            g.sharpness = 0.55
            g.grain = 0.4
            g.vignette = 0.35
        },
        LookPreset("industrial.steelBlue", "Steel Blue", .industrial, "Cold metal blues") { g in
            g.exposure = -0.05
            g.temperature = -0.5
            g.contrast = 0.35
            g.saturation = -0.35
            g.shadowBalance = RGBVector(-0.04, 0, 0.05)
            g.highlightBalance = RGBVector(-0.02, 0.01, 0.05)
            g.sharpness = 0.3
        },
        LookPreset("industrial.concrete", "Concrete", .industrial, "Nearly colourless, flat grey") { g in
            g.contrast = 0.2
            g.highlights = -0.15
            g.shadows = 0.1
            g.saturation = -0.7
            g.temperature = -0.05
            g.midtoneBalance = RGBVector(0, 0.005, 0.01)
            g.fade = 0.15
            g.sharpness = 0.2
        },
        LookPreset("industrial.documentary", "Desaturated Documentary", .industrial, "Honest, muted realism") { g in
            g.contrast = 0.15
            g.shadows = 0.15
            g.highlights = -0.3
            g.saturation = -0.5
            g.vibrance = 0.1
            g.temperature = 0.03
            g.fade = 0.1
            g.grain = 0.15
        },
        LookPreset("industrial.darkFactory", "Dark Factory", .industrial, "Dim, greenish work lights") { g in
            g.exposure = -0.45
            g.contrast = 0.45
            g.shadows = -0.4
            g.saturation = -0.3
            g.temperature = 0.15
            g.tint = -0.15
            g.shadowBalance = RGBVector(0, 0.02, 0.03)
            g.highlightBalance = RGBVector(0.04, 0.04, -0.03)
            g.vignette = 0.55
            g.grain = 0.3
        },
        LookPreset("industrial.coldCorporate", "Cold Corporate", .industrial, "Clean, cool and businesslike") { g in
            g.exposure = 0.1
            g.gamma = 1.05
            g.contrast = 0.1
            g.shadows = 0.15
            g.highlights = -0.1
            g.saturation = -0.2
            g.temperature = -0.25
            g.tint = 0.02
            g.sharpness = 0.15
        },
        LookPreset("industrial.cyberpunk", "Cyberpunk Neon", .industrial, "Magenta and blue neon glow") { g in
            g.exposure = -0.1
            g.contrast = 0.4
            g.saturation = 0.45
            g.vibrance = 0.3
            g.tint = 0.25
            g.shadowBalance = RGBVector(0.02, -0.03, 0.08)
            g.highlightBalance = RGBVector(0.07, -0.02, 0.05)
            g.glow = 0.35
            g.vignette = 0.3
        },
        LookPreset("industrial.urbanNight", "Urban Night", .industrial, "City lights against cool shadows") { g in
            g.exposure = -0.2
            g.contrast = 0.3
            g.saturation = 0.1
            g.temperature = -0.15
            g.shadowBalance = RGBVector(-0.02, 0.02, 0.05)
            g.highlightBalance = RGBVector(0.06, 0.03, -0.03)
            g.glow = 0.2
            g.grain = 0.25
            g.vignette = 0.35
        },
    ]

    // MARK: - Social media

    static let social: [LookPreset] = [
        LookPreset("social.tiktokPop", "TikTok Pop", .social, "Punchy, saturated colour") { g in
            g.exposure = 0.1
            g.contrast = 0.3
            g.highlights = -0.1
            g.saturation = 0.35
            g.vibrance = 0.3
            g.temperature = 0.05
            g.tint = 0.05
            g.sharpness = 0.3
        },
        LookPreset("social.instagramWarm", "Instagram Warm", .social, "Warm, slightly faded feed look") { g in
            g.contrast = 0.1
            g.highlights = -0.15
            g.fade = 0.12
            g.saturation = 0.05
            g.temperature = 0.3
            g.tint = 0.06
            g.shadowBalance = RGBVector(0.02, 0, 0.03)
            g.highlightBalance = RGBVector(0.04, 0.02, -0.02)
            g.vignette = 0.15
        },
        LookPreset("social.youtubeCreator", "YouTube Creator", .social, "Bright, sharp and colourful") { g in
            g.exposure = 0.1
            g.contrast = 0.2
            g.shadows = 0.15
            g.highlights = -0.2
            g.saturation = 0.1
            g.vibrance = 0.25
            g.temperature = 0.04
            g.sharpness = 0.35
        },
        LookPreset("social.brightLifestyle", "Bright Lifestyle", .social, "Airy, light and fresh") { g in
            g.exposure = 0.35
            g.gamma = 1.12
            g.contrast = -0.05
            g.shadows = 0.25
            g.highlights = -0.25
            g.saturation = 0.1
            g.vibrance = 0.15
            g.temperature = 0.1
            g.fade = 0.05
        },
        LookPreset("social.naturalVlog", "Natural Vlog", .social, free: true, "A little brighter and livelier than life") { g in
            g.exposure = 0.1
            g.contrast = 0.12
            g.shadows = 0.15
            g.highlights = -0.1
            g.saturation = 0.05
            g.vibrance = 0.25
            g.temperature = 0.06
            g.sharpness = 0.15
        },
        LookPreset("social.highContrast", "High Contrast", .social, "Bold blacks and bright whites") { g in
            g.contrast = 0.75
            g.shadows = -0.3
            g.highlights = 0.15
            g.saturation = 0.15
            g.sharpness = 0.4
            g.vignette = 0.2
        },
    ]
}
