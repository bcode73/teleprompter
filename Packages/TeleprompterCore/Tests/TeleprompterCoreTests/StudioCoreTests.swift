import XCTest
@testable import TeleprompterCore

// MARK: - Adjustments

final class AdjustmentTests: XCTestCase {

    func testBrightnessLiftsEveryToneEqually() {
        var grade = ColorGrade()
        grade.brightness = 0.5
        let dark = GradeMath.apply(grade, to: RGBVector(0.1, 0.1, 0.1))
        let mid = GradeMath.apply(grade, to: RGBVector(0.5, 0.5, 0.5))
        XCTAssertEqual(dark.r - 0.1, 0.1, accuracy: 1e-9)
        XCTAssertEqual(mid.r - 0.5, 0.1, accuracy: 1e-9)
        grade.brightness = -1
        XCTAssertEqual(GradeMath.apply(grade, to: RGBVector(0.1, 0.1, 0.1)).r, 0, accuracy: 1e-9)
    }

    func testNewAdjustmentsReachTheGrade() {
        var adjustments = LookAdjustments()
        adjustments.brightness = 0.3
        adjustments.vibrance = 0.4
        adjustments.gamma = 1
        adjustments.highlightWheel = ColorWheel(hueDegrees: 0, amount: 1)
        let base = PresetCatalog.preset(withID: "cinematic.goldenHour")!.grade
        let grade = base.adding(adjustments)
        XCTAssertEqual(grade.brightness, 0.3, accuracy: 1e-12)
        XCTAssertEqual(grade.vibrance, base.vibrance + 0.4, accuracy: 1e-12)
        XCTAssertEqual(grade.gamma, base.gamma * pow(2, 0.5), accuracy: 1e-12)
        XCTAssertGreaterThan(grade.highlightBalance.r, base.highlightBalance.r)
        XCTAssertLessThan(grade.highlightBalance.g, base.highlightBalance.g)
    }

    func testGammaAdjustmentsCombineExactly() {
        var a = LookAdjustments()
        a.gamma = 0.4
        var b = LookAdjustments()
        b.gamma = -0.4
        XCTAssertEqual(ColorGrade().adding(a.combined(with: b)).gamma, 1, accuracy: 1e-12)
        XCTAssertEqual(ColorGrade().adding(a).adding(b).gamma, 1, accuracy: 1e-12)
    }

    func testAdjustmentsSavedByEarlierVersionsStillDecode() throws {
        let json = #"{"exposure":0.5,"contrast":-0.2,"grain":0.3}"#
        let adjustments = try JSONDecoder().decode(LookAdjustments.self, from: Data(json.utf8))
        XCTAssertEqual(adjustments.exposure, 0.5)
        XCTAssertEqual(adjustments.contrast, -0.2)
        XCTAssertEqual(adjustments.grain, 0.3)
        XCTAssertEqual(adjustments.brightness, 0)
        XCTAssertEqual(adjustments.shadowWheel, .zero)

        var full = LookAdjustments()
        full.brightness = 0.2
        full.midtoneWheel = ColorWheel(hueDegrees: 200, amount: 0.5)
        let decoded = try JSONDecoder().decode(LookAdjustments.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(decoded, full)
    }
}

final class ColorWheelTests: XCTestCase {

    func testOffsetsKeepLuminance() {
        for hue in stride(from: 0.0, to: 360, by: 15) {
            let offset = ColorWheel(hueDegrees: hue, amount: 1).offset
            XCTAssertEqual(GradeMath.luma(offset), 0, accuracy: 1e-3, "hue \(hue)")
        }
    }

    func testHuesPointAtTheirColours() {
        let red = ColorWheel(hueDegrees: 0, amount: 1).offset
        XCTAssertGreaterThan(red.r, max(red.g, red.b))
        let green = ColorWheel(hueDegrees: 125, amount: 1).offset
        XCTAssertGreaterThan(green.g, max(green.r, green.b))
        let blue = ColorWheel(hueDegrees: 250, amount: 1).offset
        XCTAssertGreaterThan(blue.b, max(blue.r, blue.g))
    }

    func testHueAndAmountRoundTrip() {
        for hue in stride(from: 0.0, to: 360, by: 30) {
            let wheel = ColorWheel(hueDegrees: hue, amount: 0.6)
            XCTAssertEqual(wheel.hueDegrees, hue, accuracy: 1e-9)
            XCTAssertEqual(wheel.amount, 0.6, accuracy: 1e-9)
        }
        XCTAssertEqual(ColorWheel.zero.amount, 0)
    }

    func testWheelsStayInsideTheDisc() {
        let sum = ColorWheel(hueDegrees: 40, amount: 0.9) + ColorWheel(hueDegrees: 40, amount: 0.9)
        XCTAssertEqual(sum.amount, 1, accuracy: 1e-9)
        XCTAssertEqual(sum.hueDegrees, 40, accuracy: 1e-9)
        let opposite = ColorWheel(hueDegrees: 40, amount: 0.5) + ColorWheel(hueDegrees: 220, amount: 0.5)
        XCTAssertEqual(opposite.amount, 0, accuracy: 1e-9)
    }
}

// MARK: - LUTs

private let identityCube = """
# An identity table
TITLE "Identity"
LUT_3D_SIZE 2

0 0 0
1 0 0
0 1 0
1 1 0
0 0 1
1 0 1
0 1 1
1 1 1
"""

/// A 2-point table that swaps red and blue.
private let swapCube = """
LUT_3D_SIZE 2
DOMAIN_MIN 0 0 0
DOMAIN_MAX 1 1 1
0 0 0
0 0 1
0 1 0
0 1 1
1 0 0
1 0 1
1 1 0
1 1 1
"""

final class CubeLUTTests: XCTestCase {

    func testParsesHeaderCommentsAndTable() throws {
        let lut = try CubeLUT(text: identityCube)
        XCTAssertEqual(lut.title, "Identity")
        XCTAssertEqual(lut.kind, .threeDimensional)
        XCTAssertEqual(lut.size, 2)
        XCTAssertEqual(lut.values.count, 24)
        XCTAssertTrue(lut.isIdentity)
        let sample = lut.sample(RGBVector(0.3, 0.6, 0.9))
        XCTAssertEqual(sample.r, 0.3, accuracy: 1e-6)
        XCTAssertEqual(sample.g, 0.6, accuracy: 1e-6)
        XCTAssertEqual(sample.b, 0.9, accuracy: 1e-6)
    }

    func testRedChangesFastestInTheTable() throws {
        let lut = try CubeLUT(text: swapCube)
        XCTAssertFalse(lut.isIdentity)
        let out = lut.sample(RGBVector(0.8, 0.5, 0.1))
        XCTAssertEqual(out.r, 0.1, accuracy: 1e-6)
        XCTAssertEqual(out.g, 0.5, accuracy: 1e-6)
        XCTAssertEqual(out.b, 0.8, accuracy: 1e-6)
    }

    func testOneDimensionalTableAndCustomDomain() throws {
        // Inverts each channel over an input range of 0...2.
        let text = """
        LUT_1D_SIZE 3
        DOMAIN_MIN 0 0 0
        DOMAIN_MAX 2 2 2
        1 1 1
        0.5 0.5 0.5
        0 0 0
        """
        let lut = try CubeLUT(text: text)
        XCTAssertEqual(lut.kind, .oneDimensional)
        let out = lut.sample(RGBVector(0.5, 1, 2))
        XCTAssertEqual(out.r, 0.75, accuracy: 1e-6)
        XCTAssertEqual(out.g, 0.5, accuracy: 1e-6)
        XCTAssertEqual(out.b, 0, accuracy: 1e-6)
    }

    func testWindowsLineEndingsAndLowercaseKeywords() throws {
        let text = identityCube.replacingOccurrences(of: "LUT_3D_SIZE", with: "lut_3d_size")
            .replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try CubeLUT(text: text).size, 2)
    }

    func testRejectsBrokenFiles() {
        XCTAssertThrowsError(try CubeLUT(text: "0 0 0\n1 1 1")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .missingSize)
        }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 2\n0 0 0\n1 1 1")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .wrongNumberOfEntries(expected: 8, found: 2))
        }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 2\n0 0 zero")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .invalidLine(2))
        }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 200")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .unsupportedSize(200))
        }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 2\nLUT_1D_SIZE 2")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .conflictingSizes)
        }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_1D_SIZE 2\nDOMAIN_MIN 1 1 1\nDOMAIN_MAX 0 0 0\n0 0 0\n1 1 1")) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .invalidDomain)
        }
        XCTAssertThrowsError(try CubeLUT(data: Data(count: CubeLUT.maximumFileSize + 1))) { error in
            XCTAssertEqual(error as? CubeLUT.ParseError, .tooLarge)
        }
    }

    /// The colour table applies the LUT first and the grade on its output.
    func testColourTableAppliesTheLUTBeforeTheGrade() throws {
        let lut = try CubeLUT(text: swapCube)
        var grade = ColorGrade()
        grade.exposure = 0.5
        let table = ColorCube.data(for: grade, lut: lut, dimension: 9)
        let input = RGBVector(0.75, 0.5, 0.25)
        let sampled = ColorCube.sample(table, dimension: 9, at: input)
        let expected = GradeMath.apply(grade, to: lut.sample(input))
        XCTAssertEqual(sampled.r, expected.r, accuracy: 0.01)
        XCTAssertEqual(sampled.g, expected.g, accuracy: 0.01)
        XCTAssertEqual(sampled.b, expected.b, accuracy: 0.01)
    }
}

// MARK: - Library

final class StudioLookLibraryTests: XCTestCase {

    func testLUTLooksResolveWithTheirTable() throws {
        var library = LookLibrary()
        let imported = try XCTUnwrap(library.addImportedLUT(named: "Film Emulation"))
        let lut = try CubeLUT(text: swapCube)
        let selection = LookSelection(source: .lut(imported.id), intensity: 0.5)

        let resolved = try XCTUnwrap(library.resolve(selection) { $0 == imported.id ? lut : nil })
        XCTAssertEqual(resolved.lut?.id, imported.id)
        XCTAssertTrue(resolved.grade.isNeutral)
        XCTAssertEqual(resolved.intensity, 0.5)
        XCTAssertEqual(library.title(for: selection), "Film Emulation")

        // A table that can't be loaded leaves nothing to render.
        XCTAssertNil(library.resolve(selection))
    }

    func testLUTNamesAreUniqueAndDeletingALUTCleansUp() throws {
        var library = LookLibrary()
        let first = try XCTUnwrap(library.addImportedLUT(named: "Warm"))
        let second = try XCTUnwrap(library.addImportedLUT(named: "warm"))
        XCTAssertEqual(second.name, "warm 2")
        XCTAssertEqual(library.addImportedLUT(named: "  ")?.name, "LUT")

        var adjustments = LookAdjustments()
        adjustments.contrast = 0.2
        let custom = try XCTUnwrap(library.saveCustomPreset(named: "Warm Plus", from: LookSelection(source: .lut(first.id), adjustments: adjustments)))
        XCTAssertEqual(custom.lutID, first.id)
        library.noteUsed(LookSelection(source: .lut(first.id)))

        library.deleteImportedLUT(id: first.id)
        XCTAssertNil(library.importedLUT(withID: first.id))
        XCTAssertNil(library.customPreset(withID: custom.id)?.lutID)
        XCTAssertEqual(library.customPreset(withID: custom.id)?.adjustments.contrast, 0.2)
        XCTAssertEqual(library.validated(LookSelection(source: .lut(first.id))).source, .original)
        XCTAssertFalse(library.recentLooks.contains(.lut(first.id)))
    }

    func testCustomPresetsCarryTheirLUT() throws {
        var library = LookLibrary()
        let imported = try XCTUnwrap(library.addImportedLUT(named: "Teal"))
        let lut = try CubeLUT(text: swapCube)
        let custom = try XCTUnwrap(library.saveCustomPreset(named: "Mine", from: LookSelection(source: .lut(imported.id))))
        let resolved = library.resolve(LookSelection(source: .custom(custom.id))) { _ in lut }
        XCTAssertEqual(resolved?.lut?.id, imported.id)

        // Saving from that custom preset keeps the LUT too.
        let again = try XCTUnwrap(library.saveCustomPreset(named: "Mine", from: LookSelection(source: .custom(custom.id))))
        XCTAssertEqual(again.lutID, imported.id)
        XCTAssertEqual(again.name, "Mine 2")
    }

    func testRecentlyUsedLooks() throws {
        var library = LookLibrary()
        library.noteUsed(.original)
        XCTAssertTrue(library.recentLooks.isEmpty)

        library.noteUsed(LookSelection(source: .preset("cinematic.noir")))
        library.noteUsed(LookSelection(source: .preset("film.matte")))
        library.noteUsed(LookSelection(source: .preset("cinematic.noir")))
        library.noteUsed(LookSelection(source: .preset("no.such.preset")))
        XCTAssertEqual(library.recentLooks, [.preset("cinematic.noir"), .preset("film.matte")])

        for preset in PresetCatalog.all.prefix(20) {
            library.noteUsed(LookSelection(source: .preset(preset.id)))
        }
        XCTAssertEqual(library.recentLooks.count, LookLibrary.maximumRecents)
        XCTAssertEqual(library.recentLooks.first, .preset(PresetCatalog.all[19].id))

        let custom = try XCTUnwrap(library.saveCustomPreset(named: "A", from: .original))
        library.noteUsed(LookSelection(source: .custom(custom.id)))
        let decoded = LookLibrary.decode(from: library.encoded())
        XCTAssertEqual(decoded.recentLooks, library.recentLooks)

        library.deleteCustomPreset(id: custom.id)
        XCTAssertFalse(library.recentLooks.contains(.custom(custom.id)))
        library.clearRecents()
        XCTAssertTrue(library.recentLooks.isEmpty)
    }

    func testDuplicateAndModifyPresets() throws {
        var library = LookLibrary()
        let copy = try XCTUnwrap(library.duplicatePreset(id: "cinematic.goldenHour"))
        XCTAssertEqual(copy.name, "Golden Hour Copy")
        XCTAssertEqual(copy.grade, PresetCatalog.preset(withID: "cinematic.goldenHour")?.grade)
        XCTAssertNil(library.duplicatePreset(id: "missing"))

        // Modify: adjust the copy and fold the change into it.
        var adjustments = LookAdjustments()
        adjustments.exposure = -0.3
        let edited = LookSelection(source: .custom(copy.id), intensity: 0.7, adjustments: adjustments)
        let lookBefore = library.resolve(edited)
        let clean = library.updateCustomPreset(from: edited)
        XCTAssertEqual(clean, LookSelection(source: .custom(copy.id), intensity: 0.7))
        let updated = try XCTUnwrap(library.customPreset(withID: copy.id))
        XCTAssertEqual(updated.adjustments.exposure, -0.3, accuracy: 1e-12)
        XCTAssertEqual(updated.intensity, 0.7)
        // Folding the adjustments in doesn't change the look.
        XCTAssertEqual(library.resolve(clean), lookBefore)

        let second = try XCTUnwrap(library.duplicateCustomPreset(id: copy.id))
        XCTAssertEqual(second.name, "Golden Hour Copy Copy")
        XCTAssertEqual(second.adjustments, updated.adjustments)
        XCTAssertNotEqual(second.id, copy.id)
    }

    func testFreeTierCannotUseImportedLUTs() {
        let free = FeatureAccess(purchasedTier: .free, mode: .freemium)
        let lutLook = LookSelection(source: .lut(UUID()))
        XCTAssertEqual(free.sanitized(lutLook).source, .original)
        let everyone = FeatureAccess(purchasedTier: .free, mode: .allFeaturesFree)
        XCTAssertEqual(everyone.sanitized(lutLook), lutLook)
    }

    func testProPlanFollowsThePlannedPremiumFeatures() {
        let free = FeatureAccess(purchasedTier: .free, mode: .freemium)
        let pro: [PremiumFeature] = [
            .cinematicPresets, .industrialPresets, .blockbusterPresets, .filmStockPresets, .nightPresets,
            .customPresets, .lutImport, .advancedLookControls,
            .advancedEditing, .advancedPhotoEditing, .voiceFollow, .advancedRecording, .rawCapture,
        ]
        for feature in PremiumFeature.allCases {
            XCTAssertEqual(free.isAvailable(feature), !pro.contains(feature), feature.rawValue)
            XCTAssertEqual(ProPlan.requiresPro(feature), pro.contains(feature), feature.rawValue)
        }
        // While payments are off nothing is locked, whatever the plan says.
        let everyone = FeatureAccess(purchasedTier: .free, mode: .allFeaturesFree)
        XCTAssertTrue(PremiumFeature.allCases.allSatisfy(everyone.isAvailable))
        XCTAssertFalse(everyone.showsProBadges)
    }

    func testPurchaseScreenListsEveryProFeatureOnce() {
        let listed = ProPlan.benefits.flatMap(\.features)
        XCTAssertEqual(Set(listed), ProPlan.proFeatures, "every Pro feature needs a line on the purchase screen")
        XCTAssertEqual(listed.count, Set(listed).count, "no feature is listed twice")
        XCTAssertEqual(Set(ProPlan.benefits.map(\.id)).count, ProPlan.benefits.count)
        XCTAssertTrue(ProPlan.benefits.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.systemImage.isEmpty })
    }

    func testPlanOrderAndRanking() {
        XCTAssertEqual(Set(ProProduct.displayOrder), Set(ProProduct.allCases))
        XCTAssertEqual(ProProduct.displayOrder.count, ProProduct.allCases.count)
        XCTAssertEqual(ProProduct.displayOrder.first, ProProduct.suggested)
        XCTAssertEqual(ProProduct.best(of: [.monthly, .lifetime, .annual]), .lifetime)
        XCTAssertEqual(ProProduct.best(of: [.monthly, .annual]), .annual)
        XCTAssertNil(ProProduct.best(of: []))
    }

    func testAnnualSavings() {
        // $3.99 a month is $47.88 a year; $24.99 saves 47.8%, shown as 47.
        XCTAssertEqual(ProProduct.annualSavingsPercent(monthlyPrice: Decimal(string: "3.99")!, annualPrice: Decimal(string: "24.99")!), 47)
        // ₦1,500 a month is ₦18,000 a year; ₦9,900 saves 45%.
        XCTAssertEqual(ProProduct.annualSavingsPercent(monthlyPrice: 1500, annualPrice: 9900), 45)
        XCTAssertNil(ProProduct.annualSavingsPercent(monthlyPrice: 2, annualPrice: 24), "no saving")
        XCTAssertNil(ProProduct.annualSavingsPercent(monthlyPrice: 2, annualPrice: 30), "costs more")
        XCTAssertNil(ProProduct.annualSavingsPercent(monthlyPrice: 0, annualPrice: 10))
        XCTAssertNil(ProProduct.annualSavingsPercent(monthlyPrice: Decimal(string: "1.00")!, annualPrice: Decimal(string: "11.95")!), "under 1% rounds to nothing")
    }

    func testEveryCollectionHasItsOwnFeature() {
        let features = PresetCollection.allCases.map(PremiumFeature.collectionFeature(for:))
        XCTAssertEqual(Set(features).count, PresetCollection.allCases.count)
        XCTAssertEqual(Set(PremiumFeature.allCases.map(\.title)).count, PremiumFeature.allCases.count)
    }
}

// MARK: - Photo geometry

private func assertPoint(_ p: EditPoint, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(p.x, x, accuracy: 1e-6, file: file, line: line)
    XCTAssertEqual(p.y, y, accuracy: 1e-6, file: file, line: line)
}

final class PhotoEditRecipeTests: XCTestCase {
    let source = EditSize(width: 400, height: 300)

    func testUneditedRecipeIsTheIdentity() {
        let recipe = PhotoEditRecipe()
        XCTAssertTrue(recipe.isUnedited)
        XCTAssertFalse(recipe.hasGeometryEdits)
        XCTAssertTrue(recipe.outputTransform(source: source).isApproximatelyEqual(to: .identity))
        XCTAssertEqual(recipe.outputSize(source: source), source)
    }

    func testClockwiseTurnMovesTheTopLeftToTheTopRight() {
        var recipe = PhotoEditRecipe()
        recipe.rotateClockwise()
        XCTAssertEqual(recipe.outputSize(source: source), EditSize(width: 300, height: 400))
        let map = recipe.outputTransform(source: source)
        // Core Image coordinates: the top left of the source is (0, 300).
        assertPoint(map.apply(EditPoint(x: 0, y: 300)), 300, 400)
        assertPoint(map.apply(EditPoint(x: 400, y: 300)), 300, 0)
        assertPoint(map.apply(EditPoint(x: 0, y: 0)), 0, 400)

        recipe.rotateClockwise(); recipe.rotateClockwise(); recipe.rotateClockwise()
        XCTAssertFalse(recipe.hasGeometryEdits)
        XCTAssertTrue(recipe.outputTransform(source: source).isApproximatelyEqual(to: .identity))
    }

    func testCounterclockwiseUndoesClockwise() {
        var recipe = PhotoEditRecipe()
        recipe.setCrop(EditRect(x: 0.1, y: 0.2, width: 0.5, height: 0.4), source: source)
        recipe.flipHorizontally()
        recipe.setStraighten(7)
        let before = recipe
        recipe.rotateClockwise()
        recipe.rotateCounterclockwise()
        XCTAssertEqual(recipe.quarterTurns, before.quarterTurns)
        XCTAssertEqual(recipe.flipHorizontal, before.flipHorizontal)
        XCTAssertEqual(recipe.straighten, before.straighten)
        XCTAssertTrue(recipe.crop.isApproximatelyEqual(to: before.crop))
    }

    func testFlipsMirrorThePicture() {
        var recipe = PhotoEditRecipe()
        recipe.flipHorizontally()
        let map = recipe.outputTransform(source: source)
        assertPoint(map.apply(EditPoint(x: 0, y: 0)), 400, 0)
        recipe.flipHorizontally()
        recipe.flipVertically()
        assertPoint(recipe.outputTransform(source: source).apply(EditPoint(x: 0, y: 0)), 0, 300)
    }

    /// Every operation acts on the picture as currently shown: the new
    /// result equals the old result turned or mirrored, whatever was done
    /// before (crops, straightening, earlier turns and flips).
    func testOperationsActOnWhatTheUserSees() {
        var recipe = PhotoEditRecipe()
        recipe.setCrop(EditRect(x: 0.15, y: 0.1, width: 0.6, height: 0.5), source: source)
        recipe.setStraighten(-8)
        recipe.rotateClockwise()
        recipe.flipVertically()

        func check(_ operation: (inout PhotoEditRecipe) -> Void, visual: (EditSize) -> AffineMap, file: StaticString = #filePath, line: UInt = #line) {
            let oldSize = recipe.outputSize(source: source)
            let expected = recipe.outputTransform(source: source).then(visual(oldSize))
            var changed = recipe
            operation(&changed)
            let actual = changed.outputTransform(source: source)
            for corner in [EditPoint(x: 10, y: 20), EditPoint(x: 390, y: 280), EditPoint(x: 200, y: 150)] {
                let a = actual.apply(corner), e = expected.apply(corner)
                XCTAssertEqual(a.x, e.x, accuracy: 1.01, file: file, line: line)
                XCTAssertEqual(a.y, e.y, accuracy: 1.01, file: file, line: line)
            }
        }
        // Clockwise as seen, in y-up output coordinates: (x, y) → (y, w − x).
        check({ $0.rotateClockwise() }, visual: { AffineMap(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: $0.width) })
        check({ $0.rotateCounterclockwise() }, visual: { AffineMap(a: 0, b: 1, c: -1, d: 0, tx: $0.height, ty: 0) })
        check({ $0.flipHorizontally() }, visual: { AffineMap(a: -1, b: 0, c: 0, d: 1, tx: $0.width, ty: 0) })
        check({ $0.flipVertically() }, visual: { AffineMap(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: $0.height) })
    }

    /// Straightening enlarges the picture just enough that the output never
    /// shows anything outside the original.
    func testStraighteningNeverShowsEmptyCorners() throws {
        for angle in [-45.0, -12, -1, 3, 20, 45] {
            var recipe = PhotoEditRecipe()
            recipe.setStraighten(angle)
            let size = recipe.outputSize(source: source)
            let inverse = try XCTUnwrap(recipe.outputTransform(source: source).inverted)
            for corner in [EditPoint(x: 0, y: 0), EditPoint(x: size.width, y: 0), EditPoint(x: 0, y: size.height), EditPoint(x: size.width, y: size.height)] {
                let p = inverse.apply(corner)
                XCTAssertGreaterThanOrEqual(p.x, -1e-6, "angle \(angle)")
                XCTAssertLessThanOrEqual(p.x, source.width + 1e-6, "angle \(angle)")
                XCTAssertGreaterThanOrEqual(p.y, -1e-6, "angle \(angle)")
                XCTAssertLessThanOrEqual(p.y, source.height + 1e-6, "angle \(angle)")
            }
        }
        var recipe = PhotoEditRecipe()
        recipe.setStraighten(90)
        XCTAssertEqual(recipe.straighten, 45)
    }

    func testCropSetsTheOutputSizeAndOrigin() {
        var recipe = PhotoEditRecipe()
        recipe.setCrop(EditRect(x: 0.25, y: 0, width: 0.5, height: 0.5), source: source)
        XCTAssertEqual(recipe.outputSize(source: source), EditSize(width: 200, height: 150))
        let map = recipe.outputTransform(source: source)
        // The crop's top-left (100 px in, at the top) lands at the output's top-left.
        assertPoint(map.apply(EditPoint(x: 100, y: 300)), 0, 150)
    }

    func testAspectRatiosReshapeTheCrop() {
        var recipe = PhotoEditRecipe()
        recipe.setAspect(.square, source: source)
        XCTAssertEqual(recipe.outputSize(source: source), EditSize(width: 300, height: 300))
        XCTAssertEqual(recipe.crop.x, 0.125, accuracy: 1e-9)

        recipe.setAspect(.landscape16x9, source: source)
        let wide = recipe.outputSize(source: source)
        XCTAssertEqual(wide.width / wide.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertEqual(wide.width, 400)

        // Turning the picture turns the aspect with it.
        recipe.rotateClockwise()
        XCTAssertEqual(recipe.aspect, .portrait9x16)
        let tall = recipe.outputSize(source: source)
        XCTAssertEqual(tall.height / tall.width, 16.0 / 9.0, accuracy: 0.01)

        // A free-hand crop is conformed to the chosen aspect.
        recipe.setAspect(.square, source: source)
        recipe.setCrop(EditRect(x: 0, y: 0, width: 1, height: 0.3), source: source)
        let conformed = recipe.outputSize(source: source)
        XCTAssertEqual(conformed.width, conformed.height, accuracy: 1)

        recipe.resetGeometry()
        XCTAssertFalse(recipe.hasGeometryEdits)
        XCTAssertEqual(recipe.aspect, .free)
    }

    func testEveryAspectHasARotatedPartner() {
        for aspect in CropAspect.allCases {
            XCTAssertEqual(aspect.rotated.rotated, aspect)
            if let ratio = aspect.ratio(original: source), let turned = aspect.rotated.ratio(original: source.swapped) {
                XCTAssertEqual(ratio * turned, 1, accuracy: 1e-9, aspect.title)
            }
        }
    }

    func testRecipeRoundTripsAndToleratesBadData() throws {
        var recipe = PhotoEditRecipe(look: LookSelection(source: .preset("film.matte"), intensity: 0.6))
        recipe.rotateClockwise()
        recipe.setStraighten(4.5)
        recipe.setAspect(.portrait4x5, source: source)
        let decoded = PhotoEditRecipe.decode(from: recipe.encoded())
        XCTAssertEqual(decoded, recipe)

        let bad = #"{"quarterTurns":7,"straighten":300,"crop":{"x":-1,"y":0.5,"width":3,"height":0.2}}"#
        let repaired = try XCTUnwrap(PhotoEditRecipe.decode(from: Data(bad.utf8)))
        XCTAssertEqual(repaired.quarterTurns, 3)
        XCTAssertEqual(repaired.straighten, 45)
        XCTAssertEqual(repaired.crop.width, 1)
        XCTAssertEqual(repaired.crop.x, 0)
        XCTAssertNil(PhotoEditRecipe.decode(from: Data("nope".utf8)))
    }
}

final class CropGeometryTests: XCTestCase {
    let canvas = EditSize(width: 400, height: 300)

    func testDraggingACornerKeepsTheOppositeCorner() {
        let start = EditRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        let free = CropGeometry.resized(start, corner: .bottomRight, to: EditPoint(x: 0.9, y: 0.7), ratio: nil, canvas: canvas)
        XCTAssertEqual(free.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(free.y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(free.maxX, 0.9, accuracy: 1e-9)
        XCTAssertEqual(free.maxY, 0.7, accuracy: 1e-9)

        let topLeft = CropGeometry.resized(start, corner: .topLeft, to: EditPoint(x: -0.5, y: 0.1), ratio: nil, canvas: canvas)
        XCTAssertEqual(topLeft.x, 0, accuracy: 1e-9)
        XCTAssertEqual(topLeft.maxX, 0.8, accuracy: 1e-9)
        XCTAssertEqual(topLeft.y, 0.1, accuracy: 1e-9)
    }

    func testDraggingWithAFixedRatioKeepsTheRatioAndStaysInside() {
        let start = EditRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        for point in [EditPoint(x: 1.2, y: 0.3), EditPoint(x: 0.3, y: 1.5), EditPoint(x: 0.05, y: 0.05)] {
            let rect = CropGeometry.resized(start, corner: .bottomRight, to: point, ratio: 1, canvas: canvas)
            XCTAssertEqual(rect.width * canvas.width, rect.height * canvas.height, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(rect.x, -1e-9)
            XCTAssertLessThanOrEqual(rect.maxX, 1 + 1e-9)
            XCTAssertLessThanOrEqual(rect.maxY, 1 + 1e-9)
            XCTAssertGreaterThanOrEqual(rect.width, 0.05 - 1e-9)
            XCTAssertEqual(rect.x, 0.1, accuracy: 1e-9)
        }
    }

    func testMovingStaysInside() {
        let rect = CropGeometry.moved(EditRect(x: 0.5, y: 0.5, width: 0.4, height: 0.4), by: 0.5, -0.9)
        XCTAssertEqual(rect.x, 0.6, accuracy: 1e-9)
        XCTAssertEqual(rect.y, 0, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 0.4, accuracy: 1e-9)
    }

    func testFittedCropIsTheLargestOfItsShape() {
        let square = CropGeometry.fitted(ratio: 1, canvas: canvas)
        XCTAssertEqual(square.height, 1)
        XCTAssertEqual(square.width, 0.75, accuracy: 1e-9)
        let cinema = CropGeometry.fitted(ratio: 2.39, canvas: canvas, center: EditPoint(x: 0.5, y: 0.95))
        XCTAssertEqual(cinema.width, 1)
        XCTAssertEqual(cinema.maxY, 1, accuracy: 1e-9)
        XCTAssertEqual(CropGeometry.fitted(ratio: nil, canvas: canvas), .full)
    }

    func testStraightenScale() {
        XCTAssertEqual(CropGeometry.straightenScale(degrees: 0, canvas: canvas), 1, accuracy: 1e-12)
        XCTAssertEqual(CropGeometry.straightenScale(degrees: 10, canvas: canvas),
                       CropGeometry.straightenScale(degrees: -10, canvas: canvas.swapped), accuracy: 1e-12)
        XCTAssertGreaterThan(CropGeometry.straightenScale(degrees: 10, canvas: canvas), 1.1)
    }
}

final class EditHistoryTests: XCTestCase {

    func testUndoAndRedo() {
        var history = EditHistory(0)
        XCTAssertFalse(history.canUndo)
        history.record(1)
        history.record(2)
        history.record(2) // no change, no step
        XCTAssertEqual(history.undoCount, 2)
        history.undo()
        XCTAssertEqual(history.current, 1)
        XCTAssertTrue(history.canRedo)
        history.redo()
        XCTAssertEqual(history.current, 2)
        history.undo()
        history.record(5) // a new edit clears redo
        XCTAssertFalse(history.canRedo)
        history.undo()
        history.undo()
        XCTAssertEqual(history.current, 0)
        history.undo()
        XCTAssertEqual(history.current, 0)
    }

    func testSliderDragsMergeIntoOneStep() {
        var history = EditHistory(0)
        for value in 1...10 { history.record(value, mergeKey: "exposure") }
        XCTAssertEqual(history.undoCount, 1)
        history.endMerging()
        history.record(11, mergeKey: "exposure")
        XCTAssertEqual(history.undoCount, 2)
        history.record(12, mergeKey: "contrast")
        XCTAssertEqual(history.undoCount, 3)
        history.undo()
        XCTAssertEqual(history.current, 11)
        history.undo()
        XCTAssertEqual(history.current, 10)

        // Dragging back to where the step began leaves no step.
        var back = EditHistory(0)
        back.record(3, mergeKey: "tint")
        back.record(0, mergeKey: "tint")
        XCTAssertFalse(back.canUndo)
    }

    func testHistoryIsBoundedAndResettable() {
        var history = EditHistory(0, limit: 5)
        for value in 1...20 { history.record(value) }
        XCTAssertEqual(history.undoCount, 5)
        for _ in 0..<10 { history.undo() }
        XCTAssertEqual(history.current, 15)
        history.reset(to: 99)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, 99)
    }
}

// MARK: - Camera settings

final class PhotoSettingsTests: XCTestCase {

    func testPreferencesKeepPhotoSettings() {
        var preferences = AppPreferences()
        preferences.photo.format = .jpeg
        preferences.photo.aspect = .cinema
        preferences.photo.whiteBalance = .tungsten
        preferences.photo.look = LookSelection(source: .preset("portrait.editorial"), intensity: 0.8)
        let decoded = AppPreferences.decode(from: preferences.encoded())
        XCTAssertEqual(decoded.photo, preferences.photo)

        let old = AppPreferences.decode(from: Data(#"{"appearance":"light"}"#.utf8))
        XCTAssertEqual(old.photo, PhotoSettings())
        let unknown = AppPreferences.decode(from: Data(#"{"photo":{"format":"tiff","flash":"on"}}"#.utf8))
        XCTAssertEqual(unknown.photo.format, .heif)
        XCTAssertEqual(unknown.photo.flash, .on)
    }

    func testCameraAspectsFollowTheWayThePhoneIsHeld() {
        XCTAssertEqual(CameraAspect.standard.cropAspect(portrait: true), .portrait3x4)
        XCTAssertEqual(CameraAspect.wide.cropAspect(portrait: false), .landscape16x9)
        XCTAssertEqual(CameraAspect.cinema.cropAspect(portrait: true), .portraitCinemascope)
        XCTAssertFalse(CameraAspect.standard.cropsSensor)
        for aspect in CameraAspect.allCases {
            XCTAssertEqual(aspect.cropAspect(portrait: true).rotated, aspect.cropAspect(portrait: false))
        }
        XCTAssertNil(WhiteBalanceOption.auto.kelvin)
        XCTAssertLessThan(WhiteBalanceOption.tungsten.kelvin!, WhiteBalanceOption.daylight.kelvin!)
        XCTAssertTrue(PhotoFormatOption.proRAW.isRAW)
        XCTAssertFalse(PhotoFormatOption.heif.isRAW)
    }

    func testLevelIndicator() throws {
        let upright = try XCTUnwrap(DeviceLevel(gravityX: 0, gravityY: -1, gravityZ: 0))
        XCTAssertEqual(upright.tiltDegrees, 0, accuracy: 1e-9)
        XCTAssertTrue(upright.isLevel)
        XCTAssertFalse(upright.isLandscape)

        let angle = 5.0 * .pi / 180
        let tilted = try XCTUnwrap(DeviceLevel(gravityX: sin(angle), gravityY: -cos(angle), gravityZ: 0))
        XCTAssertEqual(tilted.tiltDegrees, 5, accuracy: 1e-9)
        XCTAssertFalse(tilted.isLevel)

        let sideways = try XCTUnwrap(DeviceLevel(gravityX: cos(angle), gravityY: sin(angle), gravityZ: 0))
        XCTAssertTrue(sideways.isLandscape)
        XCTAssertEqual(sideways.rollDegrees, 95, accuracy: 1e-9)
        XCTAssertEqual(sideways.tiltDegrees, 5, accuracy: 1e-9)

        let otherWay = try XCTUnwrap(DeviceLevel(gravityX: -1, gravityY: 0.01, gravityZ: -0.2))
        XCTAssertTrue(otherWay.isLandscape)
        XCTAssertTrue(otherWay.isLevel)

        XCTAssertNil(DeviceLevel(gravityX: 0.1, gravityY: -0.1, gravityZ: -0.99), "lying flat")
    }

    func testHorizonAngleFollowsTheInterface() throws {
        let angle = 5.0 * .pi / 180
        // Turned 5° clockwise from portrait: the horizon leans the other way.
        let tilted = try XCTUnwrap(DeviceLevel(gravityX: sin(angle), gravityY: -cos(angle), gravityZ: 0))
        XCTAssertEqual(tilted.horizonAngle(interfaceRollDegrees: 0), -5, accuracy: 1e-9)

        // Sideways (top to the right, 95°): with a portrait-only interface
        // the horizon runs up the screen; a rotated interface shows it flat.
        let sideways = try XCTUnwrap(DeviceLevel(gravityX: cos(angle), gravityY: sin(angle), gravityZ: 0))
        XCTAssertEqual(sideways.horizonAngle(interfaceRollDegrees: 0), -95, accuracy: 1e-9)
        XCTAssertEqual(sideways.horizonAngle(interfaceRollDegrees: 90), -5, accuracy: 1e-9)

        // Upside down, interface upright: wraps into −180...180.
        let upsideDown = try XCTUnwrap(DeviceLevel(gravityX: -sin(angle), gravityY: cos(angle), gravityZ: 0))
        XCTAssertEqual(upsideDown.rollDegrees, -175, accuracy: 1e-9)
        XCTAssertEqual(upsideDown.horizonAngle(interfaceRollDegrees: -90), 85, accuracy: 1e-9)
        XCTAssertEqual(upsideDown.horizonAngle(interfaceRollDegrees: 180), -5, accuracy: 1e-9)
    }
}
