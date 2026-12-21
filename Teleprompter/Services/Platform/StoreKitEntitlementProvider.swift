import Foundation
import StoreKit
import TeleprompterCore

/// StoreKit 2 entitlement source: Pro is unlocked by any active Pro
/// subscription or the lifetime purchase.
///
/// Whether Pro is actually required is decided separately, by
/// `EntitlementStore.monetizationMode`; while that is `.allFeaturesFree`
/// a purchase changes nothing the user can use.
struct StoreKitEntitlementProvider: EntitlementProviding {
    let bundleIdentifier: String

    init(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "") {
        self.bundleIdentifier = bundleIdentifier
    }

    func currentTier() async -> AccessTier {
        await currentPlans().isEmpty ? .free : .premium
    }

    /// The Pro plans the App Store says this Apple Account owns right now.
    /// Current entitlements leave out expired and refunded purchases;
    /// unverified ones are ignored.
    func currentPlans() async -> Set<ProProduct> {
        var plans: Set<ProProduct> = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.revocationDate == nil,
                  !transaction.isUpgraded,
                  let plan = ProProduct(identifier: transaction.productID, bundleIdentifier: bundleIdentifier)
            else { continue }
            plans.insert(plan)
        }
        return plans
    }
}

/// Loads the Pro products from the App Store with their localized prices.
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
