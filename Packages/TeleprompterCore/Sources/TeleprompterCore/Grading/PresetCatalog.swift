import Foundation

/// The preset collections, in the order the picker shows them. The same
/// library grades photos and videos.
public enum PresetCollection: String, Codable, CaseIterable, Sendable {
    case cinematic
    case industrial
    case film
    case portrait
    case lifestyle
    case social
    case blockbuster
    case filmStocks
    case night
    case blackAndWhite
    case travel
    case wedding
    case food

    public var title: String {
        switch self {
        case .cinematic: return "Cinematic"
        case .industrial: return "Industrial"
        case .film: return "Film"
        case .portrait: return "Portrait"
        case .lifestyle: return "Lifestyle"
        case .social: return "Social Media"
        case .blockbuster: return "Blockbuster"
        case .filmStocks: return "Film Stocks"
        case .night: return "Night & Neon"
        case .blackAndWhite: return "Black & White"
        case .travel: return "Travel"
        case .wedding: return "Wedding"
        case .food: return "Food & Product"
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
    /// Free even when its collection needs Pro (see `ProPlan`), so the
    /// free tier can try a few looks from every collection.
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

/// The built-in preset library, shared by the photo camera, the photo
/// editor, the video camera and the video editor. Every preset has its own
/// grade; tests check that no two presets look alike. IDs never change
/// (they are stored in settings and custom presets), so some IDs keep the
/// collection they were first released in.
public enum PresetCatalog {

    public static func preset(withID id: String) -> LookPreset? {
        byID[id]
    }

    public static func presets(in collection: PresetCollection) -> [LookPreset] {
        all.filter { $0.collection == collection }
    }

    public static var freePresets: [LookPreset] { all.filter(\.isFree) }

    private static let byID: [String: LookPreset] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static let all: [LookPreset] = cinematic + industrial + film + portrait + lifestyle + social
        + blockbuster + filmStocks + night + blackAndWhite + travel + wedding + food

    // MARK: - Cinematic

    static let cinematic: [LookPreset] = [
        LookPreset("cinematic.hollywoodWarm", "Hollywood", .cinematic, "Rich, warm and glowing") { g in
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
        LookPreset("cinematic.tealOrange", "Teal & Orange", .cinematic, "Teal shadows, warm skin, blockbuster contrast") { g in
            g.contrast = 0.35
            g.highlights = -0.2
            g.shadows = -0.1
            g.saturation = 0.1
            g.temperature = 0.05
            g.shadowBalance = RGBVector(-0.06, 0.015, 0.08)
            g.highlightBalance = RGBVector(0.07, 0.025, -0.05)
            g.vignette = 0.25
        },
        LookPreset("cinematic.goldenHour", "Golden Hour", .cinematic, free: true, "Late-afternoon sun") { g in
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
        LookPreset("cinematic.warm", "Cinematic Warm", .cinematic, free: true, "Warm amber midtones with deep, rich blacks") { g in
            g.temperature = 0.22
            g.contrast = 0.35
            g.shadows = -0.25
            g.gamma = 0.95
            g.saturation = -0.15
            g.midtoneBalance = RGBVector(0.03, 0.012, -0.03)
            g.shadowBalance = RGBVector(0.015, 0.0, -0.025)
            g.vignette = 0.3
            g.grain = 0.1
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
        LookPreset("cinematic.blockbuster", "Blockbuster", .cinematic, "Punchy contrast, deep teal and bright orange") { g in
            g.exposure = 0.05
            g.contrast = 0.6
            g.highlights = -0.1
            g.shadows = -0.15
            g.saturation = 0.2
            g.shadowBalance = RGBVector(-0.09, 0.02, 0.11)
            g.highlightBalance = RGBVector(0.09, 0.035, -0.07)
            g.sharpness = 0.35
            g.vignette = 0.3
        },
        LookPreset("cinematic.darkCinema", "Dark Cinema", .cinematic, "Low-key, cool and shadowy, like a night scene") { g in
            g.exposure = -0.6
            g.contrast = 0.3
            g.shadows = -0.15
            g.highlights = 0.1
            g.saturation = -0.1
            g.temperature = -0.12
            g.shadowBalance = RGBVector(-0.02, 0.0, 0.035)
            g.highlightBalance = RGBVector(0.03, 0.02, 0.0)
            g.vignette = 0.6
            g.glow = 0.1
        },
        LookPreset("cinematic.noir", "Cinema Noir", .cinematic, "High-contrast black and white") { g in
            g.monochrome = true
            g.monochromeMix = RGBVector(0.35, 0.55, 0.1)
            g.contrast = 0.55
            g.shadows = -0.25
            g.highlights = 0.1
            g.vignette = 0.5
            g.grain = 0.3
            g.sharpness = 0.3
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
        LookPreset("industrial.urbanIndustrial", "Urban Industrial", .industrial, "Muted teal-green concrete and sharp detail") { g in
            g.contrast = 0.35
            g.highlights = -0.2
            g.saturation = -0.35
            g.tint = -0.08
            g.midtoneBalance = RGBVector(-0.025, 0.015, 0.02)
            g.highlightBalance = RGBVector(0.02, 0.015, -0.01)
            g.fade = 0.08
            g.sharpness = 0.45
            g.grain = 0.2
            g.vignette = 0.25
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
    ]

    // MARK: - Film

    static let film: [LookPreset] = [
        LookPreset("cinematic.vintage35", "Vintage 35mm", .film, "Faded colour film with heavy grain") { g in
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
        LookPreset("film.analog", "Analog Film", .film, "Gentle film contrast, cyan shadows and warm highlights") { g in
            g.contrast = 0.2
            g.fade = 0.2
            g.saturation = -0.1
            g.temperature = 0.1
            g.shadowBalance = RGBVector(-0.02, 0.02, 0.035)
            g.highlightBalance = RGBVector(0.04, 0.03, -0.015)
            g.grain = 0.35
            g.glow = 0.1
            g.vignette = 0.15
        },
        LookPreset("film.retroKodak", "Retro Kodak Inspired", .film, "Warm, saturated reds and yellows of classic consumer film") { g in
            g.contrast = 0.3
            g.saturation = 0.22
            g.temperature = 0.28
            g.tint = -0.04
            g.midtoneBalance = RGBVector(0.035, 0.02, -0.045)
            g.highlightBalance = RGBVector(0.03, 0.03, -0.06)
            g.shadowBalance = RGBVector(0.01, -0.005, -0.02)
            g.fade = 0.08
            g.grain = 0.25
        },
        LookPreset("film.softVintage", "Soft Vintage", .film, "Pastel, rosy and faded") { g in
            g.exposure = 0.1
            g.contrast = -0.15
            g.fade = 0.3
            g.saturation = -0.3
            g.temperature = 0.15
            g.tint = 0.1
            g.shadowBalance = RGBVector(0.025, -0.005, 0.045)
            g.highlightBalance = RGBVector(0.03, 0.01, 0.0)
            g.glow = 0.15
            g.grain = 0.2
        },
        LookPreset("film.classicBW", "Classic Black & White", .film, "Balanced black and white with gentle contrast") { g in
            g.monochrome = true
            g.contrast = 0.15
            g.shadows = 0.1
            g.highlights = -0.1
            g.grain = 0.15
        },
        LookPreset("film.matte", "Matte Film", .film, "Flat matte blacks with crisp midtones") { g in
            g.fade = 0.5
            g.contrast = 0.3
            g.highlights = -0.15
            g.saturation = -0.05
            g.temperature = -0.03
            g.shadowBalance = RGBVector(0.0, 0.01, 0.02)
            g.grain = 0.1
        },
    ]

    // MARK: - Portrait

    static let portrait: [LookPreset] = [
        LookPreset("portrait.editorial", "Editorial", .portrait, "Cool, refined and slightly desaturated") { g in
            g.contrast = 0.3
            g.highlights = -0.15
            g.shadows = -0.05
            g.saturation = -0.25
            g.vibrance = 0.1
            g.temperature = -0.08
            g.midtoneBalance = RGBVector(0.01, 0.0, 0.0)
            g.fade = 0.05
            g.sharpness = 0.3
        },
        LookPreset("portrait.luxury", "Luxury Portrait", .portrait, "Rich golden highlights and velvety shadows") { g in
            g.exposure = -0.05
            g.contrast = 0.25
            g.shadows = -0.15
            g.highlights = -0.2
            g.vibrance = 0.15
            g.temperature = 0.12
            g.tint = 0.12
            g.shadowBalance = RGBVector(0.015, -0.005, 0.01)
            g.highlightBalance = RGBVector(0.05, 0.03, -0.01)
            g.glow = 0.2
            g.vignette = 0.35
            g.sharpness = 0.1
        },
        LookPreset("cinematic.naturalSkin", "Natural Skin", .portrait, free: true, "Flattering, true-to-life skin tones") { g in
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
        LookPreset("portrait.beautyStudio", "Beauty Studio", .portrait, "Bright, soft light with smooth, rosy skin") { g in
            g.exposure = 0.25
            g.contrast = -0.1
            g.highlights = -0.2
            g.shadows = 0.25
            g.saturation = -0.05
            g.vibrance = 0.1
            g.temperature = 0.08
            g.tint = 0.1
            g.midtoneBalance = RGBVector(0.02, 0.0, 0.01)
            g.glow = 0.35
        },
        LookPreset("portrait.fashion", "Fashion Magazine", .portrait, "Bold contrast, cool highlights and magenta shadows") { g in
            g.contrast = 0.45
            g.highlights = 0.05
            g.shadows = -0.2
            g.saturation = 0.1
            g.temperature = -0.1
            g.tint = 0.06
            g.shadowBalance = RGBVector(0.025, -0.015, 0.035)
            g.highlightBalance = RGBVector(0.0, 0.0, 0.03)
            g.sharpness = 0.45
            g.vignette = 0.15
        },
        LookPreset("cinematic.cleanStudio", "Clean Commercial", .portrait, free: true, "Bright, crisp and neutral") { g in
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
        LookPreset("portrait.softGlamour", "Soft Glamour", .portrait, "Dreamy glow with warm pink tones") { g in
            g.exposure = 0.1
            g.contrast = -0.15
            g.highlights = -0.1
            g.fade = 0.15
            g.saturation = -0.05
            g.temperature = 0.15
            g.tint = 0.14
            g.highlightBalance = RGBVector(0.03, 0.01, 0.02)
            g.glow = 0.5
            g.vignette = 0.15
        },
        LookPreset("portrait.headshot", "Professional Headshot", .portrait, "Crisp, even light with clean, true-to-life skin") { g in
            g.exposure = 0.12
            g.contrast = 0.3
            g.highlights = -0.25
            g.shadows = 0.2
            g.saturation = -0.12
            g.vibrance = 0.12
            g.temperature = 0.08
            g.midtoneBalance = RGBVector(0.012, 0.004, -0.01)
            g.sharpness = 0.4
            g.vignette = 0.2
        },
    ]

    // MARK: - Lifestyle

    static let lifestyle: [LookPreset] = [
        LookPreset("lifestyle.tropical", "Tropical", .lifestyle, "Turquoise water, lush greens and sun-kissed skin") { g in
            g.exposure = 0.1
            g.contrast = 0.2
            g.shadows = 0.1
            g.saturation = 0.3
            g.vibrance = 0.3
            g.temperature = 0.1
            g.tint = -0.1
            g.midtoneBalance = RGBVector(-0.025, 0.02, 0.015)
            g.highlightBalance = RGBVector(0.03, 0.03, -0.02)
        },
        LookPreset("lifestyle.sunset", "Sunset", .lifestyle, "Orange and magenta sky with purple shadows") { g in
            g.exposure = -0.05
            g.temperature = 0.45
            g.tint = 0.2
            g.contrast = 0.25
            g.highlights = -0.2
            g.saturation = 0.2
            g.shadowBalance = RGBVector(0.03, -0.015, 0.045)
            g.highlightBalance = RGBVector(0.08, 0.01, -0.02)
            g.glow = 0.2
            g.vignette = 0.25
        },
        LookPreset("industrial.urbanNight", "Urban Night", .lifestyle, "City lights against cool shadows") { g in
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
        LookPreset("lifestyle.street", "Street Photography", .lifestyle, "Contrasty, gritty and understated") { g in
            g.contrast = 0.45
            g.highlights = -0.1
            g.shadows = -0.15
            g.saturation = -0.25
            g.temperature = 0.05
            g.fade = 0.03
            g.sharpness = 0.4
            g.grain = 0.3
            g.vignette = 0.25
        },
        LookPreset("lifestyle.travel", "Travel", .lifestyle, "Clear blue skies and vivid landscapes") { g in
            g.exposure = 0.15
            g.contrast = 0.15
            g.highlights = -0.35
            g.shadows = 0.15
            g.saturation = 0.2
            g.vibrance = 0.3
            g.temperature = -0.05
            g.tint = -0.1
            g.midtoneBalance = RGBVector(-0.015, 0.01, 0.02)
            g.sharpness = 0.25
        },
        LookPreset("lifestyle.vibrant", "Vibrant Lifestyle", .lifestyle, "Bright, warm and full of colour") { g in
            g.exposure = 0.2
            g.gamma = 1.05
            g.contrast = 0.2
            g.shadows = 0.1
            g.highlights = -0.15
            g.saturation = 0.3
            g.vibrance = 0.2
            g.temperature = 0.15
            g.tint = 0.03
            g.glow = 0.1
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
