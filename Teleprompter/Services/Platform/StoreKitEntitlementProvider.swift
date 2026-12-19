import Foundation
import StoreKit
import TeleprompterCore

/// StoreKit 2 entitlement source, ready for when premium features exist.
///
/// Not used yet: the app is free and `EntitlementStore` is created with
/// `FreeEntitlementProvider`. To launch a paid tier:
/// 1. Create the products in App Store Connect (and a StoreKit configuration
///    file for local testing).
/// 2. Build a paywall that calls `Product.products(for:)` and `purchase()`.
/// 3. Create `EntitlementStore(provider: StoreKitEntitlementProvider(...))`
///    in `AppServices`, and call `refresh()` on launch and when
///    `Transaction.updates` delivers a transaction.
struct StoreKitEntitlementProvider: EntitlementProviding {
    /// Product identifiers (subscriptions or non-consumables) that grant premium.
    let premiumProductIdentifiers: Set<String>

    func currentTier() async -> AccessTier {
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if premiumProductIdentifiers.contains(transaction.productID), transaction.revocationDate == nil {
                return .premium
            }
        }
        return .free
    }
}
