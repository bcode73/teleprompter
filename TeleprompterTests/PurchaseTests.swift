import StoreKit
import StoreKitTest
import XCTest
import TeleprompterCore
@testable import Teleprompter

/// Buys Pro through StoreKit's local test environment, using the products
/// in Config/Lumacue.storekit (the same identifiers as App Store Connect).
@MainActor
final class PurchaseTests: XCTestCase {
    private var session: SKTestSession!
    private var defaults: UserDefaults!
    private var entitlements: EntitlementStore!
    private var purchases: PurchaseStore!

    private static let suiteName = "PurchaseTests"

    override func setUp() async throws {
        let configuration = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Config/Lumacue.storekit")
        session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()

        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        let bundleIdentifier = try XCTUnwrap(Bundle.main.bundleIdentifier)
        entitlements = EntitlementStore(provider: StoreKitEntitlementProvider(bundleIdentifier: bundleIdentifier), defaults: defaults)
        purchases = PurchaseStore(entitlements: entitlements, bundleIdentifier: bundleIdentifier)
    }

    override func tearDown() async throws {
        session?.clearTransactions()
        session = nil
        purchases = nil
        entitlements = nil
        defaults?.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
    }

    func testLoadsEveryPlanForThisBundleIdentifier() async {
        await purchases.loadProducts()
        XCTAssertEqual(purchases.availability, .loaded)
        XCTAssertEqual(Set(purchases.products.keys), Set(ProProduct.allCases), "the StoreKit file must use this app's bundle identifier")
        XCTAssertEqual(purchases.availablePlans, ProProduct.displayOrder)

        XCTAssertEqual(purchases.products[.monthly]?.type, .autoRenewable)
        XCTAssertEqual(purchases.products[.monthly]?.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertEqual(purchases.products[.annual]?.type, .autoRenewable)
        XCTAssertEqual(purchases.products[.annual]?.subscription?.subscriptionPeriod.unit, .year)
        XCTAssertEqual(purchases.products[.monthly]?.subscription?.subscriptionGroupID, purchases.products[.annual]?.subscription?.subscriptionGroupID)
        XCTAssertEqual(purchases.products[.lifetime]?.type, .nonConsumable)
        XCTAssertEqual(purchases.annualSavingsPercent, 47)
    }

    func testBuyingAPlanUnlocksPro() async {
        entitlements.setPreviewsProLaunch(true)
        XCTAssertEqual(entitlements.mode, .freemium)
        XCTAssertFalse(entitlements.isAvailable(.voiceFollow))

        await purchases.loadProducts()
        let outcome = await purchases.purchase(.annual)

        XCTAssertEqual(outcome, .purchased)
        XCTAssertEqual(purchases.ownedPlan, .annual)
        XCTAssertEqual(entitlements.purchasedTier, .premium)
        XCTAssertTrue(entitlements.access.isPro)
        XCTAssertTrue(PremiumFeature.allCases.allSatisfy(entitlements.isAvailable))
    }

    func testLifetimeIsShownOverASubscription() async {
        await purchases.loadProducts()
        let monthly = await purchases.purchase(.monthly)
        XCTAssertEqual(monthly, .purchased)
        XCTAssertEqual(purchases.ownedPlan, .monthly)
        let lifetime = await purchases.purchase(.lifetime)
        XCTAssertEqual(lifetime, .purchased)
        XCTAssertEqual(purchases.ownedPlans, [.monthly, .lifetime])
        XCTAssertEqual(purchases.ownedPlan, .lifetime)
    }

    func testAskToBuyLeavesProLockedUntilApproved() async {
        session.askToBuyEnabled = true
        entitlements.setPreviewsProLaunch(true)
        await purchases.loadProducts()

        let outcome = await purchases.purchase(.monthly)

        XCTAssertEqual(outcome, .pending)
        XCTAssertNil(purchases.ownedPlan)
        XCTAssertEqual(entitlements.purchasedTier, .free)
        XCTAssertFalse(entitlements.isAvailable(.voiceFollow))
    }

    func testExpiredSubscriptionLocksProAgain() async throws {
        await purchases.loadProducts()
        let outcome = await purchases.purchase(.monthly)
        XCTAssertEqual(outcome, .purchased)

        let identifier = try XCTUnwrap(purchases.products[.monthly]?.id)
        try session.expireSubscription(productIdentifier: identifier)
        // The test environment applies the expiry in the background.
        for _ in 0..<40 where purchases.ownedPlan != nil {
            try await Task.sleep(for: .milliseconds(250))
            await purchases.refreshOwnership()
        }

        XCTAssertNil(purchases.ownedPlan)
        XCTAssertEqual(entitlements.purchasedTier, .free)
    }

    func testWithoutThePreviewTheShippedModeApplies() {
        XCTAssertTrue(entitlements.isTestBuild, "debug builds are test builds")
        XCTAssertFalse(entitlements.previewsProLaunch)
        XCTAssertEqual(entitlements.mode, EntitlementStore.monetizationMode)
        XCTAssertTrue(entitlements.offersPro)
        if EntitlementStore.monetizationMode == .allFeaturesFree {
            // While payments are off every feature is free, Pro or not.
            XCTAssertTrue(PremiumFeature.allCases.allSatisfy(entitlements.isAvailable))
            XCTAssertFalse(entitlements.access.showsProBadges)
        }
    }

    func testSubscriptionWording() async throws {
        await purchases.loadProducts()
        let monthly = try XCTUnwrap(purchases.products[.monthly]?.subscription?.subscriptionPeriod)
        let annual = try XCTUnwrap(purchases.products[.annual]?.subscription?.subscriptionPeriod)
        XCTAssertEqual(SubscriptionText.unitName(monthly), "month")
        XCTAssertEqual(SubscriptionText.periodName(annual), "year")
    }
}
