import Foundation

/// The signature collections: film-style grades for whole genres, film
/// stock character, night and neon, black and white, travel, weddings and
/// food. Each one is a finished look, so a picture is ready in one tap
/// without editing by hand. Names describe a character, never a brand.
extension PresetCatalog {

    // MARK: - Blockbuster

    static let blockbuster: [LookPreset] = [
        LookPreset("blockbuster.desertEpic", "Desert Epic", .blockbuster, free: true, "Scorched amber light and deep teal shade") { g in
            g.temperature = 0.4
            g.contrast = 0.35
            g.highlights = -0.25
            g.saturation = -0.05
            g.shadowBalance = RGBVector(-0.03, 0.03, 0.05)
            g.midtoneBalance = RGBVector(0.05, 0.02, -0.04)
            g.highlightBalance = RGBVector(0.06, 0.03, -0.05)
            g.vignette = 0.3
            g.grain = 0.15
        },
        LookPreset("blockbuster.sciFiSteel", "Sci-Fi Steel", .blockbuster, "Clinical cyan light on cold, hard surfaces") { g in
            g.temperature = -0.3
            g.tint = -0.12
            g.contrast = 0.4
            g.saturation = -0.3
            g.shadowBalance = RGBVector(-0.04, 0.02, 0.05)
            g.highlightBalance = RGBVector(-0.02, 0.04, 0.05)
            g.sharpness = 0.35
            g.vignette = 0.2
        },
        LookPreset("blockbuster.spyThriller", "Spy Thriller", .blockbuster, "Steely greens, crushed blacks, tension in every frame") { g in
            g.exposure = -0.1
            g.contrast = 0.5
            g.shadows = -0.3
            g.saturation = -0.35
            g.tint = -0.15
            g.shadowBalance = RGBVector(-0.02, 0.04, 0.02)
            g.midtoneBalance = RGBVector(-0.01, 0.03, 0.0)
            g.vignette = 0.4
            g.grain = 0.2
        },
        LookPreset("blockbuster.periodDrama", "Period Drama", .blockbuster, "Candlelit warmth with soft, aged highlights") { g in
            g.temperature = 0.3
            g.contrast = 0.15
            g.highlights = -0.35
            g.saturation = -0.2
            g.fade = 0.2
            g.midtoneBalance = RGBVector(0.04, 0.02, -0.02)
            g.highlightBalance = RGBVector(0.05, 0.04, 0.0)
            g.glow = 0.3
            g.vignette = 0.45
        },
        LookPreset("blockbuster.heistGold", "Heist Gold", .blockbuster, "Glossy gold and green, slick and expensive") { g in
            g.contrast = 0.45
            g.highlights = -0.15
            g.saturation = 0.15
            g.temperature = 0.2
            g.tint = -0.2
            g.shadowBalance = RGBVector(-0.01, 0.03, -0.01)
            g.highlightBalance = RGBVector(0.07, 0.05, -0.06)
            g.sharpness = 0.25
            g.vignette = 0.3
        },
        LookPreset("blockbuster.wasteland", "Wasteland", .blockbuster, "Bleached, dusty and burnt orange") { g in
            g.exposure = 0.1
            g.contrast = 0.55
            g.saturation = -0.45
            g.temperature = 0.5
            g.highlights = 0.1
            g.shadowBalance = RGBVector(0.02, 0.0, -0.03)
            g.highlightBalance = RGBVector(0.06, 0.02, -0.06)
            g.grain = 0.35
            g.vignette = 0.35
        },
    ]

    // MARK: - Film stocks

    static let filmStocks: [LookPreset] = [
        LookPreset("stock.warmNegative400", "Warm Negative 400", .filmStocks, free: true, "Creamy skin, soft greens, gentle grain") { g in
            g.exposure = 0.1
            g.contrast = -0.05
            g.highlights = -0.3
            g.saturation = -0.1
            g.temperature = 0.15
            g.fade = 0.15
            g.midtoneBalance = RGBVector(0.03, 0.015, -0.01)
            g.shadowBalance = RGBVector(-0.01, 0.015, 0.02)
            g.grain = 0.3
        },
        LookPreset("stock.daylightSlide100", "Daylight Slide 100", .filmStocks, "Punchy slide film: deep blues, rich reds") { g in
            g.contrast = 0.45
            g.shadows = -0.2
            g.saturation = 0.35
            g.temperature = -0.05
            g.shadowBalance = RGBVector(-0.01, 0.0, 0.04)
            g.highlightBalance = RGBVector(0.02, 0.01, -0.01)
            g.vignette = 0.2
            g.grain = 0.1
        },
        LookPreset("stock.tungsten500T", "Tungsten 500T", .filmStocks, "Night film balanced for lamps: cyan cast, red halation") { g in
            g.exposure = -0.05
            g.temperature = -0.4
            g.tint = 0.05
            g.contrast = 0.2
            g.saturation = 0.05
            g.shadowBalance = RGBVector(-0.03, 0.02, 0.06)
            g.highlightBalance = RGBVector(0.08, 0.02, -0.02)
            g.glow = 0.35
            g.grain = 0.4
        },
        LookPreset("stock.pastel160", "Pastel Negative 160", .filmStocks, "Airy pastels, lifted blacks, true skin") { g in
            g.exposure = 0.2
            g.contrast = -0.25
            g.highlights = -0.2
            g.saturation = -0.2
            g.tint = 0.05
            g.fade = 0.3
            g.midtoneBalance = RGBVector(0.02, 0.01, 0.01)
            g.grain = 0.2
        },
        LookPreset("stock.expired", "Expired Film", .filmStocks, "Shifted colour, magenta highlights, heavy grain") { g in
            g.contrast = 0.1
            g.saturation = -0.15
            g.temperature = 0.2
            g.tint = 0.2
            g.fade = 0.35
            g.shadowBalance = RGBVector(-0.02, 0.04, 0.03)
            g.highlightBalance = RGBVector(0.06, -0.01, 0.03)
            g.grain = 0.55
            g.vignette = 0.35
        },
        LookPreset("stock.crossProcess", "Cross Process", .filmStocks, "Slide film in the wrong chemicals: yellow highs, blue lows") { g in
            g.contrast = 0.5
            g.saturation = 0.25
            g.tint = -0.1
            g.shadowBalance = RGBVector(-0.03, 0.0, 0.08)
            g.highlightBalance = RGBVector(0.06, 0.07, -0.08)
            g.grain = 0.2
        },
    ]

    // MARK: - Night & neon

    static let night: [LookPreset] = [
        LookPreset("night.neonNoir", "Neon Noir", .night, free: true, "Magenta and cyan lights in inky darkness") { g in
            g.exposure = -0.25
            g.contrast = 0.45
            g.shadows = -0.3
            g.saturation = 0.3
            g.tint = 0.15
            g.shadowBalance = RGBVector(0.0, 0.02, 0.06)
            g.highlightBalance = RGBVector(0.08, -0.02, 0.06)
            g.glow = 0.35
            g.vignette = 0.45
        },
        LookPreset("night.midnightBlue", "Midnight Blue", .night, "Deep blue night with clean highlights") { g in
            g.exposure = -0.3
            g.temperature = -0.55
            g.contrast = 0.3
            g.saturation = -0.15
            g.shadowBalance = RGBVector(-0.03, 0.0, 0.08)
            g.vignette = 0.4
            g.grain = 0.15
        },
        LookPreset("night.sodiumStreet", "Sodium Street", .night, "Orange street lamps against blue-black shadows") { g in
            g.exposure = -0.15
            g.contrast = 0.35
            g.temperature = 0.35
            g.saturation = 0.1
            g.shadowBalance = RGBVector(-0.03, 0.01, 0.07)
            g.highlightBalance = RGBVector(0.09, 0.04, -0.07)
            g.glow = 0.25
            g.grain = 0.3
        },
        LookPreset("night.pinkNeon", "Pink Neon", .night, "Hot pink glow, purple shadows, club energy") { g in
            g.exposure = -0.1
            g.contrast = 0.3
            g.saturation = 0.35
            g.tint = 0.35
            g.shadowBalance = RGBVector(0.03, -0.02, 0.06)
            g.highlightBalance = RGBVector(0.07, -0.01, 0.04)
            g.glow = 0.45
            g.vignette = 0.3
        },
        LookPreset("night.rainCity", "Rain City", .night, "Wet streets, teal reflections, soft glow") { g in
            g.exposure = -0.2
            g.contrast = 0.25
            g.saturation = -0.2
            g.temperature = -0.2
            g.tint = -0.1
            g.shadowBalance = RGBVector(-0.03, 0.03, 0.04)
            g.highlightBalance = RGBVector(0.02, 0.03, 0.02)
            g.glow = 0.3
            g.grain = 0.25
            g.vignette = 0.35
        },
        LookPreset("night.moonlight", "Moonlight", .night, "Silver-blue, quiet and desaturated") { g in
            g.exposure = -0.35
            g.contrast = 0.2
            g.saturation = -0.6
            g.temperature = -0.3
            g.highlights = -0.1
            g.shadowBalance = RGBVector(-0.01, 0.01, 0.04)
            g.highlightBalance = RGBVector(0.0, 0.02, 0.04)
            g.vignette = 0.5
            g.grain = 0.2
        },
    ]

    // MARK: - Black & white

    static let blackAndWhite: [LookPreset] = [
        LookPreset("mono.silverGelatin", "Silver Gelatin", .blackAndWhite, free: true, "Rich darkroom print with deep, smooth blacks") { g in
            g.monochrome = true
            g.monochromeMix = RGBVector(0.3, 0.6, 0.1)
            g.contrast = 0.35
            g.shadows = -0.15
            g.highlights = -0.15
            g.grain = 0.25
            g.vignette = 0.25
        },
        LookPreset("mono.highKey", "High Key Mono", .blackAndWhite, "Bright, airy black and white") { g in
            g.monochrome = true
            g.exposure = 0.35
            g.contrast = -0.1
            g.shadows = 0.3
            g.highlights = 0.15
            g.sharpness = 0.2
        },
        LookPreset("mono.inkNoir", "Ink Noir", .blackAndWhite, "Graphic black and white, almost no greys") { g in
            g.monochrome = true
            g.monochromeMix = RGBVector(0.45, 0.45, 0.1)
            g.exposure = -0.1
            g.contrast = 0.8
            g.shadows = -0.4
            g.sharpness = 0.4
            g.vignette = 0.55
            g.grain = 0.45
        },
        LookPreset("mono.softMono", "Soft Mono", .blackAndWhite, "Matte, gentle black and white") { g in
            g.monochrome = true
            g.contrast = -0.2
            g.highlights = -0.2
            g.fade = 0.4
            g.grain = 0.3
        },
        LookPreset("mono.redFilter", "Red Filter", .blackAndWhite, "Dark skies and bright skin, like a red lens filter") { g in
            g.monochrome = true
            g.monochromeMix = RGBVector(0.8, 0.2, 0.0)
            g.contrast = 0.3
            g.shadows = -0.1
            g.vignette = 0.3
        },
        LookPreset("mono.selenium", "Selenium Tone", .blackAndWhite, "Toned print: cool purple-brown shadows, warm paper") { g in
            g.monochrome = true
            g.contrast = 0.25
            g.shadowBalance = RGBVector(0.02, -0.01, 0.04)
            g.highlightBalance = RGBVector(0.05, 0.03, 0.0)
            g.grain = 0.2
            g.vignette = 0.3
        },
    ]

    // MARK: - Travel

    static let travel: [LookPreset] = [
        LookPreset("travel.mediterranean", "Mediterranean", .travel, "Sun-washed walls and deep sea blue") { g in
            g.exposure = 0.15
            g.contrast = 0.2
            g.saturation = 0.15
            g.vibrance = 0.25
            g.temperature = 0.1
            g.shadowBalance = RGBVector(-0.02, 0.0, 0.05)
            g.highlightBalance = RGBVector(0.04, 0.03, -0.01)
        },
        LookPreset("travel.alpine", "Alpine", .travel, "Crisp air, cool whites, clean greens") { g in
            g.exposure = 0.1
            g.contrast = 0.3
            g.temperature = -0.2
            g.vibrance = 0.3
            g.highlights = -0.25
            g.midtoneBalance = RGBVector(-0.01, 0.02, 0.01)
            g.sharpness = 0.3
        },
        LookPreset("travel.safari", "Safari", .travel, "Dry grass gold and dusty earth") { g in
            g.temperature = 0.45
            g.contrast = 0.25
            g.saturation = -0.1
            g.vibrance = 0.15
            g.midtoneBalance = RGBVector(0.04, 0.025, -0.03)
            g.fade = 0.1
            g.vignette = 0.25
        },
        LookPreset("travel.nordicFog", "Nordic Fog", .travel, "Muted, misty and calm") { g in
            g.exposure = 0.05
            g.contrast = -0.3
            g.saturation = -0.4
            g.temperature = -0.15
            g.fade = 0.3
            g.shadowBalance = RGBVector(-0.01, 0.01, 0.02)
            g.glow = 0.2
        },
        LookPreset("travel.islandBlue", "Island Blue", .travel, "Electric lagoon blues and bright sand") { g in
            g.exposure = 0.15
            g.contrast = 0.15
            g.saturation = 0.3
            g.tint = -0.08
            g.midtoneBalance = RGBVector(-0.04, 0.02, 0.04)
            g.highlightBalance = RGBVector(0.03, 0.03, 0.0)
        },
        LookPreset("travel.desertRoad", "Desert Road", .travel, "Faded road-trip colour with warm haze") { g in
            g.exposure = 0.05
            g.contrast = 0.1
            g.saturation = -0.25
            g.temperature = 0.3
            g.tint = 0.05
            g.fade = 0.25
            g.highlightBalance = RGBVector(0.05, 0.03, -0.02)
            g.grain = 0.25
        },
    ]

    // MARK: - Wedding

    static let wedding: [LookPreset] = [
        LookPreset("wedding.ivory", "Ivory", .wedding, "Soft, bright and timeless") { g in
            g.exposure = 0.25
            g.contrast = -0.15
            g.highlights = -0.3
            g.saturation = -0.15
            g.temperature = 0.1
            g.highlightBalance = RGBVector(0.03, 0.025, 0.0)
            g.glow = 0.3
        },
        LookPreset("wedding.fineArt", "Fine Art", .wedding, "Film-like pastels with creamy highlights") { g in
            g.exposure = 0.2
            g.contrast = -0.25
            g.saturation = -0.3
            g.tint = 0.06
            g.fade = 0.25
            g.midtoneBalance = RGBVector(0.02, 0.01, -0.005)
            g.grain = 0.15
        },
        LookPreset("wedding.goldenVows", "Golden Vows", .wedding, "Warm glow for sunset ceremonies") { g in
            g.exposure = 0.1
            g.temperature = 0.4
            g.contrast = 0.1
            g.highlights = -0.25
            g.vibrance = 0.15
            g.highlightBalance = RGBVector(0.07, 0.04, -0.03)
            g.glow = 0.4
            g.vignette = 0.2
        },
        LookPreset("wedding.garden", "Garden Party", .wedding, "Fresh greens and true skin tones") { g in
            g.exposure = 0.2
            g.contrast = 0.05
            g.highlights = -0.2
            g.vibrance = 0.4
            g.tint = -0.15
            g.midtoneBalance = RGBVector(0.0, 0.035, -0.015)
            g.glow = 0.2
        },
        LookPreset("wedding.blush", "Blush", .wedding, "Rosy, romantic and soft") { g in
            g.exposure = 0.15
            g.contrast = -0.1
            g.saturation = -0.1
            g.tint = 0.18
            g.temperature = 0.1
            g.highlightBalance = RGBVector(0.04, 0.0, 0.02)
            g.glow = 0.25
        },
        LookPreset("wedding.dramaticNight", "Dramatic Reception", .wedding, "Moody warm lights for evening shots") { g in
            g.exposure = -0.15
            g.contrast = 0.35
            g.shadows = -0.2
            g.temperature = 0.3
            g.saturation = -0.1
            g.highlightBalance = RGBVector(0.06, 0.03, -0.03)
            g.glow = 0.3
            g.vignette = 0.45
        },
    ]

    // MARK: - Food & product

    static let food: [LookPreset] = [
        LookPreset("food.freshMarket", "Fresh Market", .food, "Juicy colour and crisp detail") { g in
            g.exposure = 0.1
            g.contrast = 0.25
            g.saturation = 0.2
            g.vibrance = 0.35
            g.sharpness = 0.35
        },
        LookPreset("food.richPlate", "Rich Plate", .food, "Warm, dark and appetising") { g in
            g.exposure = -0.1
            g.contrast = 0.35
            g.shadows = -0.2
            g.temperature = 0.25
            g.saturation = 0.1
            g.midtoneBalance = RGBVector(0.03, 0.01, -0.02)
            g.vignette = 0.4
        },
        LookPreset("food.cleanProduct", "Clean Product", .food, "Neutral whites and accurate colour for listings") { g in
            g.exposure = 0.25
            g.contrast = 0.15
            g.highlights = 0.1
            g.shadows = 0.15
            g.temperature = -0.08
            g.sharpness = 0.3
        },
        LookPreset("food.cafeMood", "Café Mood", .food, "Coffee browns and soft window light") { g in
            g.contrast = 0.15
            g.saturation = -0.25
            g.temperature = 0.3
            g.fade = 0.2
            g.midtoneBalance = RGBVector(0.03, 0.015, -0.01)
            g.shadowBalance = RGBVector(0.02, 0.005, -0.015)
            g.grain = 0.2
        },
        LookPreset("food.studioPop", "Studio Pop", .food, "Bold colour on a bright set") { g in
            g.exposure = 0.2
            g.contrast = 0.4
            g.saturation = 0.4
            g.shadows = 0.1
            g.highlightBalance = RGBVector(0.0, 0.0, 0.02)
        },
        LookPreset("food.dessert", "Sweet Pastel", .food, "Soft pinks and creamy tones") { g in
            g.exposure = 0.25
            g.contrast = -0.2
            g.saturation = -0.05
            g.tint = 0.12
            g.fade = 0.15
            g.highlightBalance = RGBVector(0.03, 0.015, 0.02)
        },
    ]
}
