import Foundation
import StoreKit
import TeleprompterCore

/// StoreKit 2 entitlement source for when Pro goes on sale.
///
/// Not used yet: payments are off (`EntitlementStore.monetizationMode`).
/// To launch Pro:
/// 1. Create the products in App Store Connect with the identifiers in
///    `ProProduct`: two auto-renewable subscriptions (monthly, annual) in
///    one group, and a non-consumable lifetime purchase. Add a StoreKit
///    configuration file for local testing.
/// 2. Build a purchase screen with `Product.products(for: ProProduct.identifiers)`
///    and `product.purchase()`, plus Restore Purchases (`AppStore.sync()`).
/// 3. Create `EntitlementStore(provider: StoreKitEntitlementProvider())` in
///    `AppServices`, call `refresh()` at launch and for each verified
///    transaction from `Transaction.updates`, then set the monetization
///    mode to `.freemium`.
struct StoreKitEntitlementProvider: EntitlementProviding {
    let proProductIdentifiers: Set<String>

    init(proProductIdentifiers: Set<String> = ProProduct.identifiers) {
        self.proProductIdentifiers = proProductIdentifiers
    }

    func currentTier() async -> AccessTier {
        // Current entitlements include active subscriptions and
        // non-consumables, not expired or refunded ones.
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if proProductIdentifiers.contains(transaction.productID), transaction.revocationDate == nil {
                return .premium
            }
        }
        return .free
    }
}
