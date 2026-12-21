import Foundation
import StoreKit
import TeleprompterCore

/// StoreKit 2 entitlement source for when Pro goes on sale.
///
/// Not used yet: payments are off (`EntitlementStore.monetizationMode`).
/// To launch Pro:
/// 1. Create the products in App Store Connect with the identifiers from
///    `ProProduct.identifiers(bundleIdentifier:)`: two auto-renewable
///    subscriptions (monthly, annual) in one group, and a non-consumable
///    lifetime purchase. Add a StoreKit configuration file for local testing.
/// 2. Build a purchase screen from `ProStoreCatalog.loadProducts()`, showing
///    each product's localized `displayPrice` (never a price stored in the
///    app), with `product.purchase()` and Restore Purchases (`AppStore.sync()`).
/// 3. Create `EntitlementStore(provider: StoreKitEntitlementProvider())` in
///    `AppServices`, call `refresh()` at launch and for each verified
///    transaction from `Transaction.updates`, then set the monetization
///    mode to `.freemium`.
struct StoreKitEntitlementProvider: EntitlementProviding {
    let proProductIdentifiers: Set<String>

    init(proProductIdentifiers: Set<String> = ProProduct.identifiers(bundleIdentifier: Bundle.main.bundleIdentifier ?? "")) {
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

/// Loads the Pro products from the App Store with their localized prices.
/// Not used yet: there is no purchase screen while payments are off.
struct ProStoreCatalog {
    let bundleIdentifier: String

    init(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "") {
        self.bundleIdentifier = bundleIdentifier
    }

    /// The products StoreKit returns, keyed by plan. Products missing from
    /// App Store Connect are simply absent.
    func loadProducts() async throws -> [ProProduct: Product] {
        let products = try await Product.products(for: ProProduct.identifiers(bundleIdentifier: bundleIdentifier))
        var result: [ProProduct: Product] = [:]
        for product in products {
            if let plan = ProProduct(identifier: product.id, bundleIdentifier: bundleIdentifier) {
                result[plan] = product
            }
        }
        return result
    }
}
