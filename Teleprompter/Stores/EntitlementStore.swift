import Foundation
import Observation
import TeleprompterCore

/// App-wide view of premium entitlements.
///
/// Core features never consult this store. It exists so a future premium
/// feature can be gated in one line (`entitlements.isUnlocked(.cloudSync)`)
/// and so the backing provider can change from `FreeEntitlementProvider` to
/// `StoreKitEntitlementProvider` without touching feature code.
@MainActor
@Observable
final class EntitlementStore {
    private(set) var tier: AccessTier = .free
    private let provider: any EntitlementProviding

    init(provider: any EntitlementProviding = FreeEntitlementProvider()) {
        self.provider = provider
    }

    func isUnlocked(_ feature: PremiumFeature) -> Bool {
        provider.unlockedFeatures(for: tier).contains(feature)
    }

    func refresh() async {
        tier = await provider.currentTier()
    }
}
