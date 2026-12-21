import Foundation
import Observation
import TeleprompterCore

/// The app's single source of feature access.
///
/// Views and models ask `access` (a `FeatureAccess`) whether something is
/// available; the rules for what's free and what's Pro live in
/// `FeatureAccess` in TeleprompterCore, never in feature code.
///
/// Payments are not active: `monetizationMode` is `.allFeaturesFree`, so
/// every user gets every feature. To launch Pro, create the `ProProduct`
/// products in App Store Connect, build the purchase screen, switch the
/// provider to `StoreKitEntitlementProvider` in `AppServices` and set
/// `monetizationMode` to `.freemium`.
@MainActor
@Observable
final class EntitlementStore {
    static let monetizationMode: MonetizationMode = .allFeaturesFree

    private(set) var purchasedTier: AccessTier = .free
    /// Debug builds only: preview the app as a free-tier user would see it
    /// once payments are live.
    private(set) var simulatesFreeTier: Bool

    private let provider: any EntitlementProviding
    private let defaults: UserDefaults
    private static let simulateKey = "debug.simulateFreeTier"

    init(provider: any EntitlementProviding = FreeEntitlementProvider(), defaults: UserDefaults = .standard) {
        self.provider = provider
        self.defaults = defaults
        #if DEBUG
        simulatesFreeTier = defaults.bool(forKey: Self.simulateKey)
        #else
        simulatesFreeTier = false
        #endif
    }

    var access: FeatureAccess {
        if simulatesFreeTier {
            return FeatureAccess(purchasedTier: .free, mode: .freemium)
        }
        return FeatureAccess(purchasedTier: purchasedTier, mode: Self.monetizationMode)
    }

    func isAvailable(_ feature: PremiumFeature) -> Bool {
        access.isAvailable(feature)
    }

    func refresh() async {
        purchasedTier = await provider.currentTier()
    }

    #if DEBUG
    func setSimulatesFreeTier(_ value: Bool) {
        simulatesFreeTier = value
        defaults.set(value, forKey: Self.simulateKey)
    }
    #endif
}
