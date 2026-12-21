import Foundation
import Observation
import TeleprompterCore

/// The app's single source of feature access.
///
/// Views and models ask `access` (a `FeatureAccess`) whether something is
/// available; the rules for what's free and what's Pro live in
/// `FeatureAccess` and `ProPlan` in TeleprompterCore, never in feature code.
///
/// Payments are not active: `monetizationMode` is `.allFeaturesFree`, so
/// every user gets every feature and the App Store version shows no
/// purchase screen. Test builds (debug and TestFlight) can turn on
/// "Preview Pro Launch" in Settings to use the app as it will be once Pro
/// is on sale, including buying Pro with Apple's sandbox. To launch Pro,
/// set `monetizationMode` to `.freemium` (see docs/MONETIZATION.md).
@MainActor
@Observable
final class EntitlementStore {
    static let monetizationMode: MonetizationMode = .allFeaturesFree

    private(set) var purchasedTier: AccessTier = .free
    /// True in debug and TestFlight builds, where purchases go to Apple's
    /// sandbox and are never charged.
    private(set) var isTestBuild: Bool
    private var launchPreviewSetting: Bool

    private let provider: any EntitlementProviding
    private let defaults: UserDefaults
    private static let launchPreviewKey = "debug.previewProLaunch"

    init(provider: any EntitlementProviding = FreeEntitlementProvider(), defaults: UserDefaults = .standard) {
        self.provider = provider
        self.defaults = defaults
        launchPreviewSetting = defaults.bool(forKey: Self.launchPreviewKey)
        #if DEBUG
        isTestBuild = true
        #else
        // Set by `PurchaseStore` once the App Store says this is a TestFlight build.
        isTestBuild = false
        #endif
    }

    /// Test builds only: use the app as it will be once Pro is on sale.
    var previewsProLaunch: Bool { isTestBuild && launchPreviewSetting }

    /// The mode in effect: the shipped one, or freemium while previewing.
    var mode: MonetizationMode { previewsProLaunch ? .freemium : Self.monetizationMode }

    var access: FeatureAccess {
        FeatureAccess(purchasedTier: purchasedTier, mode: mode)
    }

    func isAvailable(_ feature: PremiumFeature) -> Bool {
        access.isAvailable(feature)
    }

    /// Whether Settings links to the purchase screen: once Pro is on sale,
    /// and in test builds so purchases can be tried with Apple's sandbox.
    var offersPro: Bool { mode == .freemium || isTestBuild }

    /// Re-reads the purchased tier from the provider.
    func refresh() async {
        purchasedTier = await provider.currentTier()
    }

    /// Records the tier after `PurchaseStore` has read the App Store's
    /// current entitlements.
    func update(purchasedTier: AccessTier) {
        self.purchasedTier = purchasedTier
    }

    func markAsTestBuild() {
        isTestBuild = true
    }

    func setPreviewsProLaunch(_ value: Bool) {
        launchPreviewSetting = value
        defaults.set(value, forKey: Self.launchPreviewKey)
    }
}
