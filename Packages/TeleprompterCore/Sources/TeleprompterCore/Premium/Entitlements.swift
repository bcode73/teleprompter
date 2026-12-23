import Foundation

/// Features that can be sold as part of Pro. Which of them actually need
/// Pro is decided by `ProPlan.proFeatures`.
///
/// Feature code never compares tiers itself: it asks `FeatureAccess`
/// whether a feature (or a preset, or a recording format) is available, so
/// what's free and what's Pro is decided in this one file.
public enum PremiumFeature: String, CaseIterable, Codable, Sendable, Identifiable {
    public var id: String { rawValue }

    /// The full Cinematic preset collection (the free presets stay free).
    case cinematicPresets
    /// The Industrial preset collection.
    case industrialPresets
    /// The Film preset collection.
    case filmPresets
    /// The Portrait preset collection.
    case portraitPresets
    /// The Lifestyle preset collection.
    case lifestylePresets
    /// The Social Media preset collection.
    case socialPresets
    /// The Blockbuster collection: genre grades.
    case blockbusterPresets
    /// The Film Stocks collection.
    case filmStockPresets
    /// The Night & Neon collection.
    case nightPresets
    /// The Black & White collection.
    case blackAndWhitePresets
    /// The Travel collection.
    case travelPresets
    /// The Wedding collection.
    case weddingPresets
    /// The Food & Product collection.
    case foodPresets
    /// Saving custom preset combinations.
    case customPresets
    /// Importing `.cube` LUT files and downloading LUT packs.
    case lutImport
    /// Advanced grading on top of a look: the adjustment panel in the
    /// cameras and look browser, and gamma, colour balance, fade, vignette,
    /// grain and sharpness wherever they're stored. Basic light and colour
    /// adjustments made in the photo editor are kept without it.
    case advancedLookControls
    /// 4K and 24/60 fps recording.
    case advancedRecording
    /// RAW and Apple ProRAW photo capture.
    case rawCapture
    /// Voice Follow scrolling.
    case voiceFollow
    /// Brightness/contrast and fine adjustments in the video editor.
    case advancedEditing
    /// The photo editor's advanced adjustments: gamma, fade, vignette,
    /// grain, sharpness and colour balance. Cropping, straightening and the
    /// basic light and colour adjustments are always included.
    case advancedPhotoEditing

    public var title: String {
        switch self {
        case .cinematicPresets: return "Cinematic Collection"
        case .industrialPresets: return "Industrial Collection"
        case .filmPresets: return "Film Collection"
        case .portraitPresets: return "Portrait Collection"
        case .lifestylePresets: return "Lifestyle Collection"
        case .socialPresets: return "Social Media Collection"
        case .blockbusterPresets: return "Blockbuster Collection"
        case .filmStockPresets: return "Film Stocks Collection"
        case .nightPresets: return "Night & Neon Collection"
        case .blackAndWhitePresets: return "Black & White Collection"
        case .travelPresets: return "Travel Collection"
        case .weddingPresets: return "Wedding Collection"
        case .foodPresets: return "Food & Product Collection"
        case .customPresets: return "Custom Presets"
        case .lutImport: return "LUT Import & LUT Packs"
        case .advancedLookControls: return "Advanced Look Controls"
        case .advancedRecording: return "4K & High Frame Rates"
        case .rawCapture: return "RAW & ProRAW Capture"
        case .voiceFollow: return "Voice Follow"
        case .advancedEditing: return "Advanced Video Editing"
        case .advancedPhotoEditing: return "Advanced Photo Editing"
        }
    }

    public static func collectionFeature(for collection: PresetCollection) -> PremiumFeature {
        switch collection {
        case .cinematic: return .cinematicPresets
        case .industrial: return .industrialPresets
        case .film: return .filmPresets
        case .portrait: return .portraitPresets
        case .lifestyle: return .lifestylePresets
        case .social: return .socialPresets
        case .blockbuster: return .blockbusterPresets
        case .filmStocks: return .filmStockPresets
        case .night: return .nightPresets
        case .blackAndWhite: return .blackAndWhitePresets
        case .travel: return .travelPresets
        case .wedding: return .weddingPresets
        case .food: return .foodPresets
        }
    }
}

/// The planned split between the free tier and Pro: the one table to edit
/// to change what Pro includes. Nothing here is enforced while payments are
/// off (`MonetizationMode.allFeaturesFree`).
public enum ProPlan {
    /// Features that need Pro once payments are switched on: the full
    /// Cinematic library, the Industrial, Blockbuster, Film Stocks and
    /// Night & Neon collections, advanced grading and
    /// editing, custom presets, LUT import, Voice Follow and advanced
    /// recording. Everything else, including the Film, Portrait, Lifestyle,
    /// Social Media, Black & White, Travel, Wedding and Food & Product
    /// collections, stays free.
    public static let proFeatures: Set<PremiumFeature> = [
        .cinematicPresets,
        .industrialPresets,
        .blockbusterPresets,
        .filmStockPresets,
        .nightPresets,
        .customPresets,
        .lutImport,
        .advancedLookControls,
        .advancedEditing,
        .advancedPhotoEditing,
        .voiceFollow,
        .advancedRecording,
        .rawCapture,
    ]

    public static func requiresPro(_ feature: PremiumFeature) -> Bool {
        proFeatures.contains(feature)
    }

    /// What the purchase screen lists, in order: each benefit groups the
    /// Pro features it describes. Benefits whose features are all free are
    /// left out, so the list follows `proFeatures` automatically.
    public static var benefits: [ProBenefit] {
        ProBenefit.all.compactMap { benefit in
            let features = benefit.features.filter(requiresPro)
            guard !features.isEmpty else { return nil }
            return ProBenefit(id: benefit.id, title: benefit.title, detail: benefit.detail, systemImage: benefit.systemImage, features: features)
        }
    }
}

/// One line on the purchase screen.
public struct ProBenefit: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    /// An SF Symbol name.
    public let systemImage: String
    /// The Pro features this line stands for.
    public let features: [PremiumFeature]

    /// Every benefit, before `ProPlan.benefits` drops the ones that are free.
    /// A test checks that together they cover every feature in `ProPlan.proFeatures`.
    static let all: [ProBenefit] = [
        ProBenefit(
            id: "looks",
            title: "Every Cinematic Look",
            detail: "The full Cinematic, Industrial, Blockbuster, Film Stocks and Night & Neon collections for photos and video.",
            systemImage: "camera.filters",
            features: [.cinematicPresets, .industrialPresets, .blockbusterPresets, .filmStockPresets, .nightPresets]
        ),
        ProBenefit(
            id: "grading",
            title: "Pro Grading",
            detail: "Fine-tune any look, save your own, import .cube LUTs and download LUT packs.",
            systemImage: "slider.horizontal.3",
            features: [.advancedLookControls, .customPresets, .lutImport]
        ),
        ProBenefit(
            id: "recording",
            title: "4K, 24 and 60 fps",
            detail: "Record in 4K and at cinematic or smooth frame rates.",
            systemImage: "video.fill",
            features: [.advancedRecording]
        ),
        ProBenefit(
            id: "raw",
            title: "RAW & ProRAW",
            detail: "Capture RAW photos for the most room when editing.",
            systemImage: "camera.aperture",
            features: [.rawCapture]
        ),
        ProBenefit(
            id: "voice",
            title: "Voice Follow",
            detail: "The prompter scrolls as you speak, on this iPhone.",
            systemImage: "waveform",
            features: [.voiceFollow]
        ),
        ProBenefit(
            id: "editing",
            title: "Advanced Editing",
            detail: "Grain, vignette, fade, sharpness and colour balance in the editors.",
            systemImage: "wand.and.stars",
            features: [.advancedPhotoEditing, .advancedEditing]
        ),
    ]

    public init(id: String, title: String, detail: String, systemImage: String, features: [PremiumFeature]) {
        self.id = id
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.features = features
    }
}

/// The user's purchased access level.
public enum AccessTier: String, Codable, Sendable {
    case free
    case premium
}

/// The App Store products that will unlock Pro.
///
/// Identifiers are the app's bundle identifier plus a suffix (for example
/// `com.example.studio.pro.monthly`), so renaming the app needs no code
/// change. Prices are never stored in the app: the purchase screen shows
/// StoreKit's localized `Product.displayPrice` for the user's storefront.
public enum ProProduct: String, CaseIterable, Sendable {
    case monthly
    case annual
    case lifetime

    public enum Kind: Sendable {
        case autoRenewableSubscription
        case nonConsumable
    }

    public var kind: Kind {
        switch self {
        case .monthly, .annual: return .autoRenewableSubscription
        case .lifetime: return .nonConsumable
        }
    }

    /// The product identifier to create in App Store Connect.
    public func identifier(bundleIdentifier: String) -> String {
        "\(bundleIdentifier).pro.\(rawValue)"
    }

    public static func identifiers(bundleIdentifier: String) -> Set<String> {
        Set(allCases.map { $0.identifier(bundleIdentifier: bundleIdentifier) })
    }

    /// The product a StoreKit identifier belongs to, if any.
    public init?(identifier: String, bundleIdentifier: String) {
        guard let match = Self.allCases.first(where: { $0.identifier(bundleIdentifier: bundleIdentifier) == identifier }) else { return nil }
        self = match
    }

    /// The order the purchase screen lists plans in.
    public static let displayOrder: [ProProduct] = [.annual, .monthly, .lifetime]

    /// The plan selected when the purchase screen opens.
    public static let suggested: ProProduct = .annual

    public var title: String {
        switch self {
        case .monthly: return "Monthly"
        case .annual: return "Yearly"
        case .lifetime: return "Lifetime"
        }
    }

    /// When someone owns several plans (say a subscription and then the
    /// lifetime purchase), the one to show as theirs.
    public var rank: Int {
        switch self {
        case .monthly: return 0
        case .annual: return 1
        case .lifetime: return 2
        }
    }

    /// The highest-ranked of the plans someone owns.
    public static func best(of owned: some Sequence<ProProduct>) -> ProProduct? {
        owned.max { $0.rank < $1.rank }
    }

    /// How much cheaper a year is on the yearly plan than twelve monthly
    /// payments, as a whole percentage rounded down. Nil when the yearly
    /// plan saves nothing or a price is missing.
    public static func annualSavingsPercent(monthlyPrice: Decimal, annualPrice: Decimal) -> Int? {
        guard monthlyPrice > 0, annualPrice > 0 else { return nil }
        let yearOfMonthly = monthlyPrice * 12
        guard annualPrice < yearOfMonthly else { return nil }
        let fraction = (yearOfMonthly - annualPrice) / yearOfMonthly * 100
        var value = fraction
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .down)
        let percent = NSDecimalNumber(decimal: rounded).intValue
        return percent > 0 ? percent : nil
    }
}

/// Whether payments are live.
public enum MonetizationMode: String, Sendable {
    /// Payments are not active yet, so every user gets every feature.
    case allFeaturesFree
    /// The free tier is limited and Pro unlocks the rest.
    case freemium
}

/// The single place that decides what the user can use.
public struct FeatureAccess: Equatable, Sendable {
    /// The tier features are checked against (Pro for everyone while payments are off).
    public let tier: AccessTier
    public let mode: MonetizationMode

    public init(purchasedTier: AccessTier, mode: MonetizationMode) {
        self.mode = mode
        self.tier = mode == .allFeaturesFree ? .premium : purchasedTier
    }

    /// Recording formats included in the free tier.
    public static let freeResolutions: Set<VideoResolution> = [.hd720, .hd1080]
    public static let freeFrameRates: Set<FrameRateOption> = [.fps30]

    public var isPro: Bool { tier == .premium }

    /// True when the UI should show what's Pro (lock badges).
    public var showsProBadges: Bool { mode == .freemium && !isPro }

    public func isAvailable(_ feature: PremiumFeature) -> Bool {
        tier == .premium || !ProPlan.requiresPro(feature)
    }

    // MARK: Presets

    public func requiredFeature(for preset: LookPreset) -> PremiumFeature? {
        preset.isFree ? nil : PremiumFeature.collectionFeature(for: preset.collection)
    }

    public func isAvailable(_ preset: LookPreset) -> Bool {
        requiredFeature(for: preset).map { isAvailable($0) } ?? true
    }

    /// Whether a look can be used as selected; locked parts must be removed
    /// first with `sanitized(_:)`.
    public func isAvailable(_ selection: LookSelection) -> Bool {
        sanitized(selection) == selection
    }

    /// The selection with anything the user can't access removed: a locked
    /// preset falls back to the original, advanced adjustments are dropped
    /// without Advanced Look Controls (basic light and colour stay), custom
    /// presets need Custom Presets and imported LUTs need LUT Import.
    public func sanitized(_ selection: LookSelection) -> LookSelection {
        var result = selection
        switch selection.source {
        case .original:
            break
        case .preset(let id):
            if let preset = PresetCatalog.preset(withID: id), !isAvailable(preset) {
                result.source = .original
            }
        case .custom:
            if !isAvailable(.customPresets) {
                result.source = .original
            }
        case .lut:
            if !isAvailable(.lutImport) {
                result.source = .original
            }
        }
        if !isAvailable(.advancedLookControls) {
            result.adjustments = selection.adjustments.basicOnly
        }
        return result
    }

    // MARK: Recording

    public func isAvailable(resolution: VideoResolution) -> Bool {
        Self.freeResolutions.contains(resolution) || isAvailable(.advancedRecording)
    }

    public func isAvailable(frameRate: FrameRateOption) -> Bool {
        Self.freeFrameRates.contains(frameRate) || isAvailable(.advancedRecording)
    }

    /// Recording settings limited to what the tier includes.
    public func sanitized(_ settings: RecordingSettings) -> RecordingSettings {
        var result = settings
        if !isAvailable(resolution: settings.resolution) { result.resolution = .hd1080 }
        if !isAvailable(frameRate: settings.frameRate) { result.frameRate = .fps30 }
        return result
    }

    // MARK: Teleprompter

    public func isAvailable(scrollMode: ScrollMode) -> Bool {
        scrollMode == .automatic || isAvailable(.voiceFollow)
    }
}

/// Source of the purchased tier. Backed today by `FreeEntitlementProvider`;
/// a StoreKit 2 implementation can be swapped in without touching features.
public protocol EntitlementProviding: Sendable {
    /// Re-reads entitlements (e.g. from StoreKit's current entitlements).
    func currentTier() async -> AccessTier
}

/// Used while payments are off: nobody has purchased anything.
public struct FreeEntitlementProvider: EntitlementProviding {
    public init() {}
    public func currentTier() async -> AccessTier { .free }
}
