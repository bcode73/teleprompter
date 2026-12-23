import Foundation
import Observation
import StoreKit
import TeleprompterCore

/// Buys and restores Pro with StoreKit 2, and keeps `EntitlementStore`'s
/// tier in step with what the App Store says the user owns.
///
/// Prices always come from StoreKit (`Product.displayPrice`), in the
/// user's own currency; nothing about price is stored in the app.
@MainActor
@Observable
final class PurchaseStore {
    enum Availability: Equatable {
        case notLoaded
        case loading
        case loaded
        case unavailable(String)
    }

    enum PurchaseOutcome: Equatable {
        case purchased
        /// Waiting for approval, e.g. Ask to Buy. Pro unlocks by itself if
        /// it's approved.
        case pending
        case cancelled
        case failed(String)
    }

    enum RestoreOutcome: Equatable {
        case restored
        case nothingToRestore
        case cancelled
        case failed(String)
    }

    private(set) var products: [ProProduct: Product] = [:]
    private(set) var availability: Availability = .notLoaded
    /// Plans with an introductory offer this Apple Account can still use.
    private(set) var eligibleForIntroOffer: Set<ProProduct> = []
    private(set) var ownedPlans: Set<ProProduct> = []
    private(set) var isPurchasing = false
    private(set) var isRestoring = false

    private let entitlements: EntitlementStore
    private let provider: StoreKitEntitlementProvider
    private let catalog: ProStoreCatalog
    private var updatesTask: Task<Void, Never>?

    init(entitlements: EntitlementStore, bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "") {
        self.entitlements = entitlements
        provider = StoreKitEntitlementProvider(bundleIdentifier: bundleIdentifier)
        catalog = ProStoreCatalog(bundleIdentifier: bundleIdentifier)
    }

    /// The plan to show as the user's: lifetime over yearly over monthly.
    var ownedPlan: ProProduct? { ProProduct.best(of: ownedPlans) }

    /// Plans that can be bought, in display order.
    var availablePlans: [ProProduct] {
        ProProduct.displayOrder.filter { products[$0] != nil }
    }

    /// How much the yearly plan saves over twelve monthly payments.
    var annualSavingsPercent: Int? {
        guard let monthly = products[.monthly], let annual = products[.annual] else { return nil }
        return ProProduct.annualSavingsPercent(monthlyPrice: monthly.price, annualPrice: annual.price)
    }

    /// Call once at launch: reads current entitlements, finishes any
    /// transactions left over from earlier runs and listens for new ones
    /// (renewals, refunds, Ask to Buy approvals, purchases made on other
    /// devices).
    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
                guard let self else { return }
                await self.refreshOwnership()
            }
        }
        Task {
            for await result in Transaction.unfinished {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
            }
            await refreshOwnership()
            await detectTestBuild()
        }
    }

    func stop() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    /// Reads what the App Store says this Apple Account owns.
    func refreshOwnership() async {
        ownedPlans = await provider.currentPlans()
        entitlements.update(purchasedTier: ownedPlans.isEmpty ? .free : .premium)
    }

    func loadProducts() async {
        guard availability != .loading else { return }
        availability = .loading
        do {
            let loaded = try await catalog.loadProducts()
            var eligible: Set<ProProduct> = []
            for (plan, product) in loaded {
                if let subscription = product.subscription, subscription.introductoryOffer != nil,
                   await subscription.isEligibleForIntroOffer {
                    eligible.insert(plan)
                }
            }
            products = loaded
            eligibleForIntroOffer = eligible
            availability = loaded.isEmpty
                ? .unavailable("\(Branding.proName) can't be bought right now. Please try again later.")
                : .loaded
        } catch {
            availability = .unavailable("The App Store couldn't be reached. Check your internet connection and try again.")
        }
    }

    func purchase(_ plan: ProProduct) async -> PurchaseOutcome {
        guard let product = products[plan] else {
            return .failed("This plan isn't available right now. Please try again later.")
        }
        guard !isPurchasing else { return .cancelled }
        isPurchasing = true
        defer { isPurchasing = false }

        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshOwnership()
                return .purchased
            case .success(.unverified):
                return .failed("The App Store couldn't verify this purchase, so Pro wasn't unlocked. Try Restore Purchases.")
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            return Self.isCancellation(error) ? .cancelled : .failed(Self.message(for: error))
        }
    }

    /// Asks the App Store for this Apple Account's purchases. May show an
    /// Apple Account sign-in.
    func restore() async -> RestoreOutcome {
        guard !isRestoring else { return .cancelled }
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await AppStore.sync()
        } catch {
            if Self.isCancellation(error) { return .cancelled }
            return .failed(Self.message(for: error))
        }
        await refreshOwnership()
        return ownedPlans.isEmpty ? .nothingToRestore : .restored
    }

    // MARK: - Private

    /// TestFlight builds run against Apple's sandbox: purchases there are
    /// free, so the launch preview can be offered.
    private func detectTestBuild() async {
        guard !entitlements.isTestBuild else { return }
        guard let result = try? await AppTransaction.shared, case .verified(let appTransaction) = result else { return }
        if appTransaction.environment != .production {
            entitlements.markAsTestBuild()
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if let storeError = error as? StoreKitError, case .userCancelled = storeError { return true }
        return error is CancellationError
    }

    private static func message(for error: Error) -> String {
        if let purchaseError = error as? Product.PurchaseError, case .purchaseNotAllowed = purchaseError {
            return "Purchases aren't allowed on this iPhone. They can be turned on in Settings › Screen Time › Content & Privacy Restrictions."
        }
        if let storeError = error as? StoreKitError {
            switch storeError {
            case .networkError:
                return "The App Store couldn't be reached. Check your internet connection and try again."
            case .notAvailableInStorefront:
                return "\(Branding.proName) isn't available in your country or region."
            default:
                break
            }
        }
        return "The purchase couldn't be completed. \(error.localizedDescription)"
    }
}
