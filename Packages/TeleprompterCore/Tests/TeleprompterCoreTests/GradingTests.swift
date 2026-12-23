import XCTest
@testable import TeleprompterCore

/// A palette covering skin, sky, foliage, neutrals and saturated colours.
private let palette: [RGBVector] = [
    RGBVector(0, 0, 0), RGBVector(0.1, 0.1, 0.1), RGBVector(0.5, 0.5, 0.5), RGBVector(0.9, 0.9, 0.9), RGBVector(1, 1, 1),
    RGBVector(0.86, 0.62, 0.5),   // light skin
    RGBVector(0.55, 0.36, 0.26),  // dark skin
    RGBVector(0.4, 0.6, 0.85),    // sky
    RGBVector(0.25, 0.45, 0.2),   // foliage
    RGBVector(0.9, 0.1, 0.1), RGBVector(0.1, 0.8, 0.2), RGBVector(0.1, 0.2, 0.9),
    RGBVector(0.2, 0.15, 0.3),    // dark shadow
    RGBVector(0.95, 0.85, 0.6),   // warm highlight
]

private func maxDifference(_ a: RGBVector, _ b: RGBVector) -> Double {
    max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b))
}

final class GradeMathTests: XCTestCase {

    func testNeutralGradeIsIdentity() {
        for color in palette {
            let out = GradeMath.apply(.neutral, to: color)
            XCTAssertLessThan(maxDifference(out, color), 1e-9)
        }
    }

    func testZeroIntensityReturnsOriginalAndFullIntensityReturnsGrade() {
        let grade = PresetCatalog.preset(withID: "cinematic.tealOrange")!.grade
        for color in palette {
            XCTAssertLessThan(maxDifference(GradeMath.apply(grade, to: color, intensity: 0), color), 1e-12)
            XCTAssertLessThan(maxDifference(GradeMath.apply(grade, to: color, intensity: 1), GradeMath.apply(grade, to: color)), 1e-12)
        }
    }

    func testIntensityBlendsOriginalWithGradedImage() {
        let grade = PresetCatalog.preset(withID: "cinematic.goldenHour")!.grade
        let color = RGBVector(0.4, 0.5, 0.6)
        let graded = GradeMath.apply(grade, to: color)
        let half = GradeMath.apply(grade, to: color, intensity: 0.5)
        XCTAssertEqual(half.r, (color.r + graded.r) / 2, accuracy: 1e-12)
        XCTAssertEqual(half.g, (color.g + graded.g) / 2, accuracy: 1e-12)
        XCTAssertEqual(half.b, (color.b + graded.b) / 2, accuracy: 1e-12)
    }

    func testExposureBrightensAndDarkens() {
        var up = ColorGrade(); up.exposure = 1
        var down = ColorGrade(); down.exposure = -1
        let grey = RGBVector(0.4, 0.4, 0.4)
        XCTAssertGreaterThan(GradeMath.luma(GradeMath.apply(up, to: grey)), 0.5)
        XCTAssertLessThan(GradeMath.luma(GradeMath.apply(down, to: grey)), 0.3)
        // One stop doubles linear light.
        let linearIn = GradeMath.toLinear(0.4)
        XCTAssertEqual(GradeMath.toLinear(GradeMath.apply(up, to: grey).r), linearIn * 2, accuracy: 1e-6)
    }

    func testWarmAndCoolTemperatureKeepGreysBalancedInBrightness() {
        var warm = ColorGrade(); warm.temperature = 1
        var cool = ColorGrade(); cool.temperature = -1
        let grey = RGBVector(0.5, 0.5, 0.5)
        let w = GradeMath.apply(warm, to: grey)
        let c = GradeMath.apply(cool, to: grey)
        XCTAssertGreaterThan(w.r, w.b)
        XCTAssertGreaterThan(c.b, c.r)
        XCTAssertEqual(GradeMath.luma(w), 0.5, accuracy: 0.03)
        XCTAssertEqual(GradeMath.luma(c), 0.5, accuracy: 0.03)
    }

    func testTintShiftsGreenAndMagenta() {
        var magenta = ColorGrade(); magenta.tint = 1
        var green = ColorGrade(); green.tint = -1
        let grey = RGBVector(0.5, 0.5, 0.5)
        XCTAssertLessThan(GradeMath.apply(magenta, to: grey).g, 0.5)
        XCTAssertGreaterThan(GradeMath.apply(green, to: grey).g, 0.5)
    }

    func testContrastSpreadsAndFlattensTones() {
        var more = ColorGrade(); more.contrast = 1
        var less = ColorGrade(); less.contrast = -1
        let dark = RGBVector(0.25, 0.25, 0.25), light = RGBVector(0.75, 0.75, 0.75)
        XCTAssertLessThan(GradeMath.apply(more, to: dark).r, 0.25)
        XCTAssertGreaterThan(GradeMath.apply(more, to: light).r, 0.75)
        XCTAssertGreaterThan(GradeMath.apply(less, to: dark).r, 0.25)
        XCTAssertLessThan(GradeMath.apply(less, to: light).r, 0.75)
        // Mid-grey is the pivot.
        XCTAssertEqual(GradeMath.apply(more, to: RGBVector(0.5, 0.5, 0.5)).r, 0.5, accuracy: 1e-9)
    }

    func testHighlightsAndShadowsKeepBlackAndWhiteAndStayMonotonic() {
        for highlights in [-1.0, 1.0] {
            for shadows in [-1.0, 1.0] {
                XCTAssertEqual(GradeMath.toneCurve(0, highlights: highlights, shadows: shadows), 0, accuracy: 1e-12)
                XCTAssertEqual(GradeMath.toneCurve(1, highlights: highlights, shadows: shadows), 1, accuracy: 1e-12)
                var previous = -1.0
                for step in 0...100 {
                    let value = GradeMath.toneCurve(Double(step) / 100, highlights: highlights, shadows: shadows)
                    XCTAssertGreaterThanOrEqual(value, previous)
                    previous = value
                }
            }
        }
        var lifted = ColorGrade(); lifted.shadows = 1
        XCTAssertGreaterThan(GradeMath.apply(lifted, to: RGBVector(0.3, 0.3, 0.3)).r, 0.3)
        var recovered = ColorGrade(); recovered.highlights = -1
        XCTAssertLessThan(GradeMath.apply(recovered, to: RGBVector(0.7, 0.7, 0.7)).r, 0.7)
    }

    func testSaturationExtremes() {
        var mono = ColorGrade(); mono.saturation = -1
        let out = GradeMath.apply(mono, to: RGBVector(0.9, 0.2, 0.1))
        XCTAssertEqual(out.r, out.g, accuracy: 1e-9)
        XCTAssertEqual(out.g, out.b, accuracy: 1e-9)

        var vivid = ColorGrade(); vivid.saturation = 0.5
        let input = RGBVector(0.6, 0.4, 0.4)
        let boosted = GradeMath.apply(vivid, to: input)
        XCTAssertGreaterThan(boosted.r - boosted.g, input.r - input.g)
    }

    func testVibranceFavoursMutedColours() {
        var vibrant = ColorGrade(); vibrant.vibrance = 1
        let muted = RGBVector(0.55, 0.5, 0.45), saturated = RGBVector(0.9, 0.2, 0.1)
        let mutedGain = (GradeMath.apply(vibrant, to: muted).r - GradeMath.apply(vibrant, to: muted).b) / (muted.r - muted.b)
        let saturatedGain = (GradeMath.apply(vibrant, to: saturated).r - GradeMath.apply(vibrant, to: saturated).b) / (saturated.r - saturated.b)
        XCTAssertGreaterThan(mutedGain, saturatedGain)
    }

    func testFadeLiftsBlacks() {
        var faded = ColorGrade(); faded.fade = 1
        XCTAssertEqual(GradeMath.apply(faded, to: RGBVector(0, 0, 0)).r, 0.14, accuracy: 1e-9)
        XCTAssertLessThan(GradeMath.apply(faded, to: RGBVector(1, 1, 1)).r, 1)
    }

    func testColourBalanceTintsShadowsAndHighlightsSeparately() {
        var split = ColorGrade()
        split.shadowBalance = RGBVector(-0.1, 0, 0.1)
        split.highlightBalance = RGBVector(0.1, 0, -0.1)
        let shadow = GradeMath.apply(split, to: RGBVector(0.15, 0.15, 0.15))
        let highlight = GradeMath.apply(split, to: RGBVector(0.85, 0.85, 0.85))
        XCTAssertGreaterThan(shadow.b, shadow.r)
        XCTAssertGreaterThan(highlight.r, highlight.b)
    }

    func testOutputAlwaysInRange() {
        var extreme = ColorGrade()
        extreme.exposure = 2; extreme.contrast = 1; extreme.saturation = 1; extreme.vibrance = 1
        extreme.temperature = 1; extreme.shadowBalance = RGBVector(0.25, 0.25, 0.25)
        for color in palette {
            let out = GradeMath.apply(extreme, to: color)
            for v in [out.r, out.g, out.b] {
                XCTAssertTrue((0...1).contains(v))
            }
        }
    }

    func testGradeValuesAreClampedWhenDecoded() throws {
        let json = #"{"exposure": 9, "contrast": -4, "gamma": 0.1, "vignette": 3, "shadowBalance": {"r": 1, "g": -1, "b": 0}}"#
        let grade = try JSONDecoder().decode(ColorGrade.self, from: Data(json.utf8))
        XCTAssertEqual(grade.exposure, 2)
        XCTAssertEqual(grade.contrast, -1)
        XCTAssertEqual(grade.gamma, 0.5)
        XCTAssertEqual(grade.vignette, 1)
        XCTAssertEqual(grade.shadowBalance, RGBVector(0.25, -0.25, 0))
        XCTAssertEqual(grade.saturation, 0)
    }
}

final class ColorCubeTests: XCTestCase {

    func testNeutralCubeIsIdentity() {
        let data = ColorCube.data(for: .neutral, dimension: 9)
        XCTAssertEqual(data.count, 9 * 9 * 9 * 4)
        // Red changes fastest: entry 1 is (1/8, 0, 0).
        XCTAssertEqual(data[4], 1.0 / 8, accuracy: 1e-6)
        XCTAssertEqual(data[5], 0, accuracy: 1e-6)
        // Blue changes slowest: entry 81 is (0, 0, 1/8).
        XCTAssertEqual(data[81 * 4 + 2], 1.0 / 8, accuracy: 1e-6)
        for color in palette {
            XCTAssertLessThan(maxDifference(ColorCube.sample(data, dimension: 9, at: color), color), 1e-5)
        }
    }

    func testCubeMatchesDirectMathClosely() {
        for preset in PresetCatalog.all {
            let data = ColorCube.data(for: preset.grade)
            for color in palette {
                let direct = GradeMath.apply(preset.grade, to: color)
                let sampled = ColorCube.sample(data, dimension: ColorCube.defaultDimension, at: color)
                XCTAssertLessThan(maxDifference(direct, sampled), 0.02, "\(preset.name) at \(color)")
            }
        }
    }

    func testCubeGenerationIsFastEnoughForSliders() {
        let grade = PresetCatalog.preset(withID: "cinematic.vintage35")!.grade
        let start = Date()
        _ = ColorCube.data(for: grade)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }
}

final class PresetCatalogTests: XCTestCase {

    func testCollectionsMatchTheSpecification() {
        XCTAssertEqual(PresetCollection.allCases, [
            .cinematic, .industrial, .film, .portrait, .lifestyle, .social,
            .blockbuster, .filmStocks, .night, .blackAndWhite, .travel, .wedding, .food,
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .cinematic).map(\.name), [
            "Hollywood", "Teal & Orange", "Golden Hour", "Cinematic Warm", "Cinematic Cool",
            "Moody Shadows", "Soft Film", "Blockbuster", "Dark Cinema", "Cinema Noir",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .industrial).map(\.name), [
            "Industrial Grit", "Steel Blue", "Concrete", "Dark Factory", "Urban Industrial",
            "Desaturated Documentary", "Cold Corporate", "Cyberpunk Neon",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .film).map(\.name), [
            "Vintage 35mm", "Analog Film", "Retro Kodak Inspired", "Soft Vintage", "Classic Black & White", "Matte Film",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .portrait).map(\.name), [
            "Editorial", "Luxury Portrait", "Natural Skin", "Beauty Studio", "Fashion Magazine",
            "Clean Commercial", "Soft Glamour", "Professional Headshot",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .lifestyle).map(\.name), [
            "Tropical", "Sunset", "Urban Night", "Street Photography", "Travel", "Vibrant Lifestyle",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .social).map(\.name), [
            "TikTok Pop", "Instagram Warm", "YouTube Creator", "Bright Lifestyle", "Natural Vlog", "High Contrast",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .blockbuster).map(\.name), [
            "Desert Epic", "Sci-Fi Steel", "Spy Thriller", "Period Drama", "Heist Gold", "Wasteland",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .filmStocks).map(\.name), [
            "Warm Negative 400", "Daylight Slide 100", "Tungsten 500T", "Pastel Negative 160", "Expired Film", "Cross Process",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .night).map(\.name), [
            "Neon Noir", "Midnight Blue", "Sodium Street", "Pink Neon", "Rain City", "Moonlight",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .blackAndWhite).map(\.name), [
            "Silver Gelatin", "High Key Mono", "Ink Noir", "Soft Mono", "Red Filter", "Selenium Tone",
        ])
        XCTAssertEqual(PresetCatalog.presets(in: .travel).count, 6)
        XCTAssertEqual(PresetCatalog.presets(in: .wedding).count, 6)
        XCTAssertEqual(PresetCatalog.presets(in: .food).count, 6)
        XCTAssertEqual(PresetCatalog.all.count, 86)
        XCTAssertEqual(Set(PresetCatalog.all.map(\.name)).count, 86, "names must be unique")
    }

    /// Looks saved before the library grew keep working: their IDs still
    /// resolve, now under the names the new collections use.
    func testEarlierPresetIDsStillResolve() {
        let renamed = [
            "cinematic.tealOrange": "Teal & Orange", "cinematic.hollywoodWarm": "Hollywood",
            "cinematic.noir": "Cinema Noir", "cinematic.cleanStudio": "Clean Commercial",
            "cinematic.vintage35": "Vintage 35mm", "cinematic.naturalSkin": "Natural Skin",
            "industrial.urbanNight": "Urban Night",
        ]
        for (id, name) in renamed {
            XCTAssertEqual(PresetCatalog.preset(withID: id)?.name, name, id)
        }
    }

    func testIdentifiersAreUniqueAndResolvable() {
        let ids = PresetCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for id in ids {
            XCTAssertEqual(PresetCatalog.preset(withID: id)?.id, id)
        }
    }

    func testFreeSamplePresets() {
        XCTAssertEqual(
            PresetCatalog.freePresets.map(\.name).sorted(),
            [
                "Cinematic Warm", "Clean Commercial", "Desert Epic", "Golden Hour", "Natural Skin",
                "Natural Vlog", "Neon Noir", "Silver Gelatin", "Warm Negative 400",
            ]
        )
    }

    func testEveryPresetChangesTheImage() {
        for preset in PresetCatalog.all {
            XCTAssertFalse(preset.grade.isNeutral, preset.name)
            XCTAssertTrue(preset.grade.hasColorTransform, preset.name)
            let largest = palette.map { maxDifference(GradeMath.apply(preset.grade, to: $0), $0) }.max() ?? 0
            XCTAssertGreaterThan(largest, 0.04, "\(preset.name) barely changes colours")
        }
    }

    /// No two presets may be the same filter under different names: each
    /// pair must differ visibly on the test palette or in texture.
    func testEveryPairOfPresetsLooksDifferent() {
        let presets = PresetCatalog.all
        for i in presets.indices {
            for j in presets.indices where j > i {
                let a = presets[i], b = presets[j]
                let colourDifference = palette.map {
                    maxDifference(GradeMath.apply(a.grade, to: $0), GradeMath.apply(b.grade, to: $0))
                }.max() ?? 0
                let textureDifference = max(
                    abs(a.grade.vignette - b.grade.vignette), abs(a.grade.grain - b.grade.grain),
                    abs(a.grade.sharpness - b.grade.sharpness), abs(a.grade.glow - b.grade.glow)
                )
                XCTAssertTrue(colourDifference > 0.035 || textureDifference > 0.2,
                              "\(a.name) and \(b.name) look too similar (\(colourDifference))")
            }
        }
    }

    func testCharacterOfSignaturePresets() {
        func grade(_ id: String) -> ColorGrade { PresetCatalog.preset(withID: id)!.grade }

        // Noir is black and white.
        let noir = GradeMath.apply(grade("cinematic.noir"), to: RGBVector(0.9, 0.3, 0.2))
        XCTAssertEqual(noir.r, noir.g, accuracy: 1e-9)
        XCTAssertEqual(noir.g, noir.b, accuracy: 1e-9)

        // Teal & Orange: shadows lean teal, skin leans orange.
        let tealOrange = grade("cinematic.tealOrange")
        let shadow = GradeMath.apply(tealOrange, to: RGBVector(0.15, 0.15, 0.15))
        XCTAssertGreaterThan(shadow.b, shadow.r)
        let skin = GradeMath.apply(tealOrange, to: RGBVector(0.86, 0.62, 0.5))
        XCTAssertGreaterThan(skin.r - skin.b, 0.86 - 0.5)

        // Golden Hour and Hollywood Warm are warm; Steel Blue and Cinematic Cool are cool.
        let grey = RGBVector(0.5, 0.5, 0.5)
        for id in ["cinematic.goldenHour", "cinematic.hollywoodWarm", "social.instagramWarm"] {
            let out = GradeMath.apply(grade(id), to: grey)
            XCTAssertGreaterThan(out.r, out.b, id)
        }
        for id in ["industrial.steelBlue", "cinematic.cool", "industrial.coldCorporate"] {
            let out = GradeMath.apply(grade(id), to: grey)
            XCTAssertGreaterThan(out.b, out.r, id)
        }

        // Concrete and Desaturated Documentary remove most colour.
        let red = RGBVector(0.8, 0.2, 0.2)
        for id in ["industrial.concrete", "industrial.documentary"] {
            let out = GradeMath.apply(grade(id), to: red)
            XCTAssertLessThan(out.r - out.g, (red.r - red.g) * 0.6, id)
        }

        // TikTok Pop adds colour; Bright Lifestyle brightens; Moody Shadows and Dark Factory darken.
        let pop = GradeMath.apply(grade("social.tiktokPop"), to: red)
        XCTAssertGreaterThan(pop.r - pop.g, red.r - red.g)
        XCTAssertGreaterThan(GradeMath.luma(GradeMath.apply(grade("social.brightLifestyle"), to: grey)), 0.55)
        XCTAssertLessThan(GradeMath.luma(GradeMath.apply(grade("cinematic.moodyShadows"), to: grey)), 0.45)
        XCTAssertLessThan(GradeMath.luma(GradeMath.apply(grade("industrial.darkFactory"), to: grey)), 0.45)

        // Vintage, Soft Film, Analog, Soft Vintage and Matte Film lift the blacks.
        for id in ["cinematic.vintage35", "cinematic.softFilm", "film.analog", "film.softVintage", "film.matte"] {
            XCTAssertGreaterThan(GradeMath.luma(GradeMath.apply(grade(id), to: RGBVector(0, 0, 0))), 0.025, id)
        }

        // Classic Black & White is monochrome, and softer than Cinema Noir.
        let classic = GradeMath.apply(grade("film.classicBW"), to: RGBVector(0.9, 0.3, 0.2))
        XCTAssertEqual(classic.r, classic.g, accuracy: 1e-9)
        XCTAssertEqual(classic.g, classic.b, accuracy: 1e-9)
        let darkGrey = RGBVector(0.2, 0.2, 0.2)
        XCTAssertGreaterThan(GradeMath.apply(grade("film.classicBW"), to: darkGrey).r,
                             GradeMath.apply(grade("cinematic.noir"), to: darkGrey).r)

        // Blockbuster pushes contrast and the teal/orange split further than Teal & Orange.
        let blockbusterShadow = GradeMath.apply(grade("cinematic.blockbuster"), to: RGBVector(0.15, 0.15, 0.15))
        XCTAssertGreaterThan(blockbusterShadow.b - blockbusterShadow.r, shadow.b - shadow.r)

        // Warm looks, cool looks, dark looks and bright looks.
        for id in ["cinematic.warm", "film.retroKodak", "lifestyle.sunset", "portrait.softGlamour"] {
            let out = GradeMath.apply(grade(id), to: grey)
            XCTAssertGreaterThan(out.r, out.b, id)
        }
        for id in ["cinematic.darkCinema", "portrait.fashion"] {
            let out = GradeMath.apply(grade(id), to: grey)
            XCTAssertGreaterThanOrEqual(out.b, out.r, id)
        }
        XCTAssertLessThan(GradeMath.luma(GradeMath.apply(grade("cinematic.darkCinema"), to: grey)), 0.42)
        for id in ["portrait.beautyStudio", "lifestyle.vibrant"] {
            XCTAssertGreaterThan(GradeMath.luma(GradeMath.apply(grade(id), to: grey)), 0.52, id)
        }

        // Sunset and Soft Glamour lean magenta; Tropical and Urban Industrial lean green.
        for id in ["lifestyle.sunset", "portrait.softGlamour"] {
            let out = GradeMath.apply(grade(id), to: grey)
            XCTAssertGreaterThan((out.r + out.b) / 2, out.g, id)
        }
        let foliage = RGBVector(0.25, 0.45, 0.2)
        let tropical = GradeMath.apply(grade("lifestyle.tropical"), to: foliage)
        XCTAssertGreaterThan(tropical.g - tropical.r, foliage.g - foliage.r)

        // Street Photography and Editorial are more muted than the original.
        for id in ["lifestyle.street", "portrait.editorial", "industrial.urbanIndustrial"] {
            let out = GradeMath.apply(grade(id), to: red)
            XCTAssertLessThan(out.r - out.g, red.r - red.g, id)
        }
    }
}

final class LookSelectionTests: XCTestCase {

    func testOriginalWithoutAdjustmentsNeedsNoProcessing() {
        XCTAssertNil(LookSelection.original.resolve(customPresets: []))
        XCTAssertNil(LookSelection(source: .preset("cinematic.noir"), intensity: 0).resolve(customPresets: []))
    }

    func testPresetResolvesToItsGrade() {
        let look = LookSelection(source: .preset("cinematic.goldenHour"), intensity: 0.7)
        let resolved = look.resolve(customPresets: [])
        XCTAssertEqual(resolved?.grade, PresetCatalog.preset(withID: "cinematic.goldenHour")?.grade)
        XCTAssertEqual(resolved?.intensity, 0.7)
    }

    func testAdjustmentsAddToThePreset() {
        var adjustments = LookAdjustments()
        adjustments.exposure = 0.5
        adjustments.grain = 0.2
        let look = LookSelection(source: .preset("cinematic.vintage35"), adjustments: adjustments)
        let base = PresetCatalog.preset(withID: "cinematic.vintage35")!.grade
        let resolved = look.resolve(customPresets: [])!
        XCTAssertEqual(resolved.grade.exposure, base.exposure + 0.5, accuracy: 1e-12)
        XCTAssertEqual(resolved.grade.grain, base.grain + 0.2, accuracy: 1e-12)
    }

    func testAdjustmentsOnOriginalImage() {
        var adjustments = LookAdjustments()
        adjustments.contrast = 0.3
        let resolved = LookSelection(adjustments: adjustments).resolve(customPresets: [])
        XCTAssertEqual(resolved?.grade.contrast, 0.3)
    }

    func testCustomPresetResolvesAndRoundTrips() throws {
        var adjustments = LookAdjustments()
        adjustments.temperature = -0.2
        let custom = CustomPreset(name: "My Look", basePresetID: "industrial.steelBlue", adjustments: adjustments, intensity: 0.8)
        let look = LookSelection(source: .custom(custom.id), intensity: 0.8)
        let resolved = look.resolve(customPresets: [custom])!
        XCTAssertEqual(resolved.grade.temperature, -0.7, accuracy: 1e-12)

        let data = try JSONEncoder().encode([custom])
        XCTAssertEqual(try JSONDecoder().decode([CustomPreset].self, from: data), [custom])

        let selectionData = try JSONEncoder().encode(look)
        XCTAssertEqual(try JSONDecoder().decode(LookSelection.self, from: selectionData), look)
    }

    func testMissingCustomPresetFallsBackToOriginal() {
        let look = LookSelection(source: .custom(UUID()))
        XCTAssertNil(look.resolve(customPresets: []))
        XCTAssertEqual(look.title(customPresets: []), "Original")
    }

    func testPreferencesKeepTheLook() throws {
        var preferences = AppPreferences()
        preferences.look = LookSelection(source: .preset("social.tiktokPop"), intensity: 0.4)
        let decoded = AppPreferences.decode(from: preferences.encoded())
        XCTAssertEqual(decoded.look, preferences.look)
        // Older stored preferences have no look.
        let old = AppPreferences.decode(from: Data(#"{"appearance":"dark"}"#.utf8))
        XCTAssertEqual(old.look, .original)
        XCTAssertEqual(old.appearance, .dark)
    }
}

final class FeatureAccessTests: XCTestCase {

    func testPaymentsOffUnlocksEverything() {
        let access = FeatureAccess(purchasedTier: .free, mode: .allFeaturesFree)
        XCTAssertTrue(access.isPro)
        XCTAssertFalse(access.showsProBadges)
        for feature in PremiumFeature.allCases { XCTAssertTrue(access.isAvailable(feature)) }
        for preset in PresetCatalog.all { XCTAssertTrue(access.isAvailable(preset)) }
        XCTAssertTrue(access.isAvailable(scrollMode: .voice))
        XCTAssertTrue(access.isAvailable(resolution: .uhd4K))
    }

    func testFreeTierInFreemium() {
        let access = FeatureAccess(purchasedTier: .free, mode: .freemium)
        XCTAssertFalse(access.isPro)
        XCTAssertTrue(access.showsProBadges)
        // The Cinematic, Industrial, Blockbuster, Film Stocks and Night & Neon
        // collections need Pro; the others and the free samples don't.
        let proCollections: Set<PresetCollection> = [.cinematic, .industrial, .blockbuster, .filmStocks, .night]
        let expected = PresetCatalog.all.filter { $0.isFree || !proCollections.contains($0.collection) }
        XCTAssertEqual(PresetCatalog.all.filter(access.isAvailable).map(\.id), expected.map(\.id))
        XCTAssertTrue(expected.contains { $0.collection == .cinematic })
        XCTAssertFalse(expected.contains { $0.collection == .industrial })
        XCTAssertFalse(access.isAvailable(scrollMode: .voice))
        XCTAssertTrue(access.isAvailable(scrollMode: .automatic))
        XCTAssertTrue(access.isAvailable(resolution: .hd1080))
        XCTAssertFalse(access.isAvailable(resolution: .uhd4K))
        XCTAssertFalse(access.isAvailable(frameRate: .fps60))
        XCTAssertFalse(access.isAvailable(frameRate: .fps24))
        XCTAssertTrue(access.isAvailable(frameRate: .fps30))
    }

    func testProTierInFreemium() {
        let access = FeatureAccess(purchasedTier: .premium, mode: .freemium)
        XCTAssertFalse(access.showsProBadges)
        XCTAssertEqual(PresetCatalog.all.filter(access.isAvailable).count, PresetCatalog.all.count)
    }

    func testSanitizingRemovesLockedParts() {
        let free = FeatureAccess(purchasedTier: .free, mode: .freemium)
        var adjustments = LookAdjustments()
        adjustments.exposure = 0.3
        adjustments.temperature = -0.2
        adjustments.grain = 0.5
        adjustments.gamma = 0.1
        adjustments.shadowWheel = ColorWheel(hueDegrees: 200, amount: 0.4)
        let locked = LookSelection(source: .preset("cinematic.noir"), intensity: 0.6, adjustments: adjustments)
        let sanitized = free.sanitized(locked)
        XCTAssertEqual(sanitized.source, .original)
        // Basic light and colour survive; advanced grading doesn't.
        XCTAssertEqual(sanitized.adjustments.exposure, 0.3)
        XCTAssertEqual(sanitized.adjustments.temperature, -0.2)
        XCTAssertEqual(sanitized.adjustments.grain, 0)
        XCTAssertEqual(sanitized.adjustments.gamma, 0)
        XCTAssertEqual(sanitized.adjustments.shadowWheel, .zero)
        XCTAssertEqual(sanitized.adjustments, adjustments.basicOnly)
        XCTAssertFalse(free.isAvailable(locked))

        let allowed = LookSelection(source: .preset("cinematic.naturalSkin"), intensity: 0.6)
        XCTAssertEqual(free.sanitized(allowed), allowed)
        XCTAssertEqual(free.sanitized(LookSelection(source: .custom(UUID()))).source, .original)

        var recording = RecordingSettings()
        recording.resolution = .uhd4K
        recording.frameRate = .fps60
        let limited = free.sanitized(recording)
        XCTAssertEqual(limited.resolution, .hd1080)
        XCTAssertEqual(limited.frameRate, .fps30)
    }

    func testProductIdentifiers() {
        let bundle = "com.example.studio"
        XCTAssertEqual(ProProduct.identifiers(bundleIdentifier: bundle), [
            "com.example.studio.pro.monthly", "com.example.studio.pro.annual", "com.example.studio.pro.lifetime",
        ])
        XCTAssertEqual(ProProduct(identifier: "com.example.studio.pro.annual", bundleIdentifier: bundle), .annual)
        XCTAssertNil(ProProduct(identifier: "com.other.app.pro.annual", bundleIdentifier: bundle))
        XCTAssertEqual(ProProduct.monthly.kind, .autoRenewableSubscription)
        XCTAssertEqual(ProProduct.annual.kind, .autoRenewableSubscription)
        XCTAssertEqual(ProProduct.lifetime.kind, .nonConsumable)
    }

    func testFreeProviderReportsFreeTier() async {
        let tier = await FreeEntitlementProvider().currentTier()
        XCTAssertEqual(tier, .free)
    }
}

final class CaptureBudgetTests: XCTestCase {
    func testGraded4KIsLimitedTo30FPS() {
        XCTAssertEqual(CaptureBudget.frameRate(requested: .fps60, resolution: .uhd4K, isGrading: true), .fps30)
        XCTAssertEqual(CaptureBudget.frameRate(requested: .fps60, resolution: .uhd4K, isGrading: false), .fps60)
        XCTAssertEqual(CaptureBudget.frameRate(requested: .fps60, resolution: .hd1080, isGrading: true), .fps60)
        XCTAssertEqual(CaptureBudget.frameRate(requested: .fps24, resolution: .uhd4K, isGrading: true), .fps24)
    }
}

final class TrimRangeTests: XCTestCase {
    func testStartsAsFullLength() {
        let range = TrimRange(assetDuration: 12)
        XCTAssertEqual(range.start, 0)
        XCTAssertEqual(range.end, 12)
        XCTAssertTrue(range.isFullLength)
    }

    func testHandlesKeepMinimumDuration() {
        var range = TrimRange(assetDuration: 10)
        range.setStart(9.9)
        XCTAssertEqual(range.start, 10 - TrimRange.minimumDuration, accuracy: 1e-9)
        range.setEnd(0)
        XCTAssertEqual(range.end, range.start + TrimRange.minimumDuration, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(range.duration, TrimRange.minimumDuration - 1e-9)
    }

    func testValuesAreClampedToTheVideo() {
        let range = TrimRange(start: -3, end: 99, assetDuration: 8)
        XCTAssertEqual(range.start, 0)
        XCTAssertEqual(range.end, 8)
        var trimmed = TrimRange(start: 2, end: 6, assetDuration: 8)
        XCTAssertEqual(trimmed.duration, 4)
        XCTAssertFalse(trimmed.isFullLength)
        XCTAssertEqual(trimmed.clamp(7), 6)
        XCTAssertEqual(trimmed.clamp(1), 2)
        trimmed.reset()
        XCTAssertTrue(trimmed.isFullLength)
    }

    func testVeryShortVideo() {
        var range = TrimRange(assetDuration: 0.3)
        range.setStart(0.2)
        XCTAssertEqual(range.start, 0)
        XCTAssertEqual(range.end, 0.3, accuracy: 1e-9)
    }
}

final class LookLibraryTests: XCTestCase {

    func testFavouritesToggleAndKeepCatalogueOrder() {
        var library = LookLibrary()
        library.toggleFavorite("social.tiktokPop")
        library.toggleFavorite("cinematic.tealOrange")
        library.toggleFavorite("not.a.preset")
        XCTAssertEqual(library.favoriteIDs, ["social.tiktokPop", "cinematic.tealOrange"])
        XCTAssertEqual(library.favoritePresets.map(\.id), ["cinematic.tealOrange", "social.tiktokPop"])
        library.toggleFavorite("social.tiktokPop")
        XCTAssertFalse(library.isFavorite("social.tiktokPop"))
        XCTAssertTrue(library.isFavorite("cinematic.tealOrange"))
    }

    func testSavingAPresetSelectionKeepsItsLook() throws {
        var library = LookLibrary()
        var adjustments = LookAdjustments()
        adjustments.exposure = 0.3
        adjustments.grain = 0.2
        let selection = LookSelection(source: .preset("cinematic.goldenHour"), intensity: 0.7, adjustments: adjustments)
        let saved = try XCTUnwrap(library.saveCustomPreset(named: "  Warm Talk  ", from: selection))
        XCTAssertEqual(saved.name, "Warm Talk")
        XCTAssertEqual(saved.basePresetID, "cinematic.goldenHour")
        XCTAssertEqual(saved.intensity, 0.7, accuracy: 1e-9)

        // Selecting the custom preset renders the same grade as the original selection.
        let original = try XCTUnwrap(selection.resolve(customPresets: []))
        let custom = LookSelection(source: .custom(saved.id), intensity: saved.intensity)
        let resolved = try XCTUnwrap(custom.resolve(customPresets: library.customPresets))
        XCTAssertEqual(resolved, original)
    }

    func testSavingFromACustomPresetCombinesAdjustments() throws {
        var library = LookLibrary()
        var first = LookAdjustments()
        first.contrast = 0.2
        let saved = try XCTUnwrap(library.saveCustomPreset(
            named: "Base",
            from: LookSelection(source: .preset("industrial.steelBlue"), intensity: 1, adjustments: first)
        ))
        var more = LookAdjustments()
        more.contrast = 0.1
        more.saturation = -0.2
        let derived = try XCTUnwrap(library.saveCustomPreset(
            named: "Base",
            from: LookSelection(source: .custom(saved.id), intensity: 0.5, adjustments: more)
        ))
        XCTAssertEqual(derived.name, "Base 2")
        XCTAssertEqual(derived.basePresetID, "industrial.steelBlue")
        XCTAssertEqual(derived.adjustments.contrast, 0.3, accuracy: 1e-9)
        XCTAssertEqual(derived.adjustments.saturation, -0.2, accuracy: 1e-9)
        XCTAssertEqual(library.customPresets.map(\.id), [derived.id, saved.id])
    }

    func testNamesAreTrimmedDefaultedAndUnique() {
        var library = LookLibrary()
        let a = library.saveCustomPreset(named: "", from: .original)
        let b = library.saveCustomPreset(named: "my look", from: .original)
        let c = library.saveCustomPreset(named: String(repeating: "x", count: 80), from: .original)
        XCTAssertEqual(a?.name, "My Look")
        XCTAssertEqual(b?.name, "my look 2")
        XCTAssertEqual(c?.name.count, LookLibrary.maximumNameLength)

        library.renameCustomPreset(id: b!.id, to: "MY LOOK")
        XCTAssertEqual(library.customPreset(withID: b!.id)?.name, "MY LOOK 2")
        library.renameCustomPreset(id: b!.id, to: "Interview")
        XCTAssertEqual(library.customPreset(withID: b!.id)?.name, "Interview")
    }

    func testLibraryIsCapped() {
        var library = LookLibrary()
        for index in 0..<LookLibrary.maximumCustomPresets {
            XCTAssertNotNil(library.saveCustomPreset(named: "Look \(index)", from: .original))
        }
        XCTAssertFalse(library.canSaveMoreCustomPresets)
        XCTAssertNil(library.saveCustomPreset(named: "One more", from: .original))
    }

    func testDeletingACustomPresetInvalidatesItsSelection() throws {
        var library = LookLibrary()
        let saved = try XCTUnwrap(library.saveCustomPreset(named: "Temp", from: LookSelection(source: .preset("cinematic.noir"))))
        let selection = LookSelection(source: .custom(saved.id), intensity: 0.8)
        XCTAssertEqual(library.validated(selection), selection)
        library.deleteCustomPreset(id: saved.id)
        XCTAssertEqual(library.validated(selection), .original)
        XCTAssertEqual(library.validated(LookSelection(source: .preset("gone"))), .original)
    }

    func testRoundTripAndCorruptData() throws {
        var library = LookLibrary()
        library.toggleFavorite("cinematic.noir")
        library.saveCustomPreset(named: "Saved", from: LookSelection(source: .preset("social.youtubeCreator"), intensity: 0.6))
        let data = try XCTUnwrap(library.encoded())
        XCTAssertEqual(LookLibrary.decode(from: data), library)
        XCTAssertEqual(LookLibrary.decode(from: Data("nonsense".utf8)), LookLibrary())
        XCTAssertEqual(LookLibrary.decode(from: nil), LookLibrary())

        let messy = Data(#"{"favoriteIDs":["cinematic.noir","cinematic.noir","nope"]}"#.utf8)
        XCTAssertEqual(LookLibrary.decode(from: messy).favoriteIDs, ["cinematic.noir"])
    }
}

final class ExportPlanningTests: XCTestCase {

    func testOnlyLooksNeedRendering() {
        XCTAssertEqual(ExportPlanning.method(hasLook: false), .passthrough)
        XCTAssertEqual(ExportPlanning.method(hasLook: true), .render)
    }

    func testBitRateKeepsSourceQualityWithinBounds() {
        // A high-quality source keeps its rate.
        XCTAssertEqual(
            ExportPlanning.videoBitRate(sourceBitRate: 20_000_000, width: 1920, height: 1080, frameRate: 30, codec: .hevc),
            20_000_000
        )
        // A low or unknown source rate is raised to the floor for the size.
        let floor = ExportPlanning.videoBitRate(sourceBitRate: nil, width: 1920, height: 1080, frameRate: 30, codec: .hevc)
        XCTAssertEqual(floor, Int((1920.0 * 1080 * 30 * 0.07).rounded()))
        XCTAssertGreaterThan(
            ExportPlanning.videoBitRate(sourceBitRate: nil, width: 1920, height: 1080, frameRate: 30, codec: .h264),
            floor
        )
        XCTAssertEqual(
            ExportPlanning.videoBitRate(sourceBitRate: 900_000_000, width: 3840, height: 2160, frameRate: 60, codec: .h264),
            150_000_000
        )
        XCTAssertGreaterThanOrEqual(
            ExportPlanning.videoBitRate(sourceBitRate: .nan, width: 0, height: 0, frameRate: .infinity, codec: .hevc),
            1_000_000
        )
    }

    func testEstimatedSizeAndRoom() {
        let estimate = ExportPlanning.estimatedBytes(sourceFileSize: 1_000_000_000, sourceDuration: 100, keptDuration: 50, method: .render)
        XCTAssertEqual(estimate, 650_000_000)
        XCTAssertEqual(ExportPlanning.estimatedBytes(sourceFileSize: 0, sourceDuration: 10, keptDuration: 5, method: .render), 0)
        XCTAssertTrue(ExportPlanning.hasRoom(availableBytes: nil, estimatedBytes: estimate))
        XCTAssertFalse(ExportPlanning.hasRoom(availableBytes: estimate, estimatedBytes: estimate))
        XCTAssertTrue(ExportPlanning.hasRoom(availableBytes: estimate + ExportPlanning.reserveBytes, estimatedBytes: estimate))
    }

    func testProgressIsClamped() {
        XCTAssertEqual(ExportPlanning.progress(at: 5, start: 2, duration: 6), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ExportPlanning.progress(at: 0, start: 2, duration: 6), 0)
        XCTAssertEqual(ExportPlanning.progress(at: 20, start: 2, duration: 6), 1)
        XCTAssertEqual(ExportPlanning.progress(at: 3, start: 2, duration: 0), 0)
    }

    func testEditedTitles() {
        XCTAssertEqual(ExportPlanning.editedTitle("Intro"), "Intro (Edited)")
        XCTAssertEqual(ExportPlanning.editedTitle("Intro (Edited)"), "Intro (Edited)")
        XCTAssertEqual(ExportPlanning.editedTitle(nil), "Edited Recording")
        XCTAssertEqual(ExportPlanning.editedTitle("  "), "Edited Recording")
    }
}
