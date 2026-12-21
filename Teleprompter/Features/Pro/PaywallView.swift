import StoreKit
import SwiftUI
import TeleprompterCore

/// The Pro purchase screen: what Pro includes, the plans with StoreKit's
/// localized prices, purchase, Restore Purchases and the subscription terms.
struct PaywallView: View {
    /// The locked feature that opened this screen, if any.
    var feature: PremiumFeature?

    @Environment(PurchaseStore.self) private var purchases
    @Environment(EntitlementStore.self) private var entitlements
    @Environment(\.dismiss) private var dismiss

    @State private var selection: ProProduct = .suggested
    @State private var alert: PaywallAlert?
    @State private var showsManageSubscriptions = false
    @State private var successCount = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.xl) {
                    header
                    if let owned = purchases.ownedPlan {
                        ownedCard(owned)
                    }
                    benefitsList
                    if purchases.ownedPlan == nil {
                        plansSection
                    }
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.xl)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                if purchases.ownedPlan == nil {
                    purchaseBar
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(purchases.isPurchasing)
        .task {
            if purchases.availability != .loaded {
                await purchases.loadProducts()
            }
            selectAvailablePlan()
        }
        .onChange(of: purchases.availablePlans) { _, _ in selectAvailablePlan() }
        .alert(
            alert?.title ?? "",
            isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
            presenting: alert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
        .sensoryFeedback(.success, trigger: successCount)
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sparkles")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(Theme.proGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .shadow(color: Color(red: 0.62, green: 0.2, blue: 0.42).opacity(0.35), radius: 16, y: 8)
                .accessibilityHidden(true)
            Text(Branding.proName)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if entitlements.isTestBuild {
                Label("Test build: purchases use Apple's sandbox and aren't charged.", systemImage: "hammer.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }
        }
        .padding(.top, Theme.Spacing.s)
    }

    private var subtitle: String {
        if let feature, purchases.ownedPlan == nil {
            return "\(feature.title) is part of \(Branding.proName), along with every other Pro look and tool."
        }
        return "Every look and every tool, for photos, video and the prompter."
    }

    // MARK: - Benefits

    private var benefitsList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            ForEach(ProPlan.benefits) { benefit in
                BenefitRow(benefit: benefit, isHighlighted: feature.map(benefit.features.contains) ?? false)
            }
        }
        .padding(Theme.Spacing.m)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    // MARK: - Plans

    @ViewBuilder
    private var plansSection: some View {
        switch purchases.availability {
        case .notLoaded, .loading:
            ProgressView("Loading plans…")
                .frame(maxWidth: .infinity, minHeight: 180)
        case .unavailable(let message):
            VStack(spacing: Theme.Spacing.s) {
                Image(systemName: "exclamationmark.icloud")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try Again") {
                    Task { await purchases.loadProducts() }
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
        case .loaded:
            VStack(spacing: Theme.Spacing.s) {
                ForEach(purchases.availablePlans, id: \.self) { plan in
                    if let product = purchases.products[plan] {
                        PlanCard(
                            plan: plan,
                            product: product,
                            isSelected: selection == plan,
                            badge: badge(for: plan),
                            offerText: offerText(for: plan, product: product)
                        ) {
                            selection = plan
                        }
                        .disabled(purchases.isPurchasing)
                    }
                }
            }
        }
    }

    private func badge(for plan: ProProduct) -> String? {
        switch plan {
        case .annual:
            return purchases.annualSavingsPercent.map { "Save \($0)%" } ?? "Best Value"
        case .lifetime:
            return "Pay Once"
        case .monthly:
            return nil
        }
    }

    private func offerText(for plan: ProProduct, product: Product) -> String? {
        guard purchases.eligibleForIntroOffer.contains(plan),
              let offer = product.subscription?.introductoryOffer
        else { return nil }
        return SubscriptionText.introductoryOffer(offer)
    }

    private func selectAvailablePlan() {
        let plans = purchases.availablePlans
        if !plans.isEmpty, !plans.contains(selection) {
            selection = plans.contains(.suggested) ? .suggested : plans[0]
        }
    }

    // MARK: - Purchase bar

    private var selectedProduct: Product? { purchases.products[selection] }

    private var purchaseBar: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Button {
                Task { await buy() }
            } label: {
                if purchases.isPurchasing {
                    ProgressView()
                        .tint(.white)
                } else {
                    Text(callToAction)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selectedProduct == nil || purchases.isPurchasing || purchases.isRestoring)

            if let product = selectedProduct {
                Text(terms(for: product))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Theme.Spacing.m) {
                Button {
                    Task { await restore() }
                } label: {
                    if purchases.isRestoring {
                        ProgressView()
                    } else {
                        Text("Restore Purchases")
                    }
                }
                .disabled(purchases.isPurchasing || purchases.isRestoring)
                Link("Terms of Use", destination: Branding.termsOfUseURL)
                if let privacy = Branding.privacyPolicyURL {
                    Link("Privacy Policy", destination: privacy)
                }
            }
            .font(.footnote)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.s)
        .padding(.bottom, Theme.Spacing.xs)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var callToAction: String {
        guard let product = selectedProduct else { return "Continue" }
        if let subscription = product.subscription {
            if purchases.eligibleForIntroOffer.contains(selection),
               subscription.introductoryOffer?.paymentMode == .freeTrial {
                return "Start Free Trial"
            }
            return "Subscribe for \(product.displayPrice)/\(SubscriptionText.unitName(subscription.subscriptionPeriod))"
        }
        return "Buy for \(product.displayPrice)"
    }

    private func terms(for product: Product) -> String {
        guard let subscription = product.subscription else {
            return "One-time purchase of \(product.displayPrice), charged to your Apple Account. No subscription."
        }
        let period = SubscriptionText.periodName(subscription.subscriptionPeriod)
        var text = ""
        if purchases.eligibleForIntroOffer.contains(selection), let offer = subscription.introductoryOffer,
           let offerText = SubscriptionText.introductoryOffer(offer) {
            text = "\(offerText), then "
        }
        text += "\(product.displayPrice) per \(period), charged to your Apple Account. "
        text += "Renews automatically unless cancelled at least 24 hours before the end of the current period. "
        text += "Manage or cancel any time in Settings › Apple Account › Subscriptions."
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: - Owned

    private func ownedCard(_ plan: ProProduct) -> some View {
        VStack(spacing: Theme.Spacing.s) {
            Label("You have \(Branding.proName)", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(ownedDescription(plan))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if entitlements.mode == .allFeaturesFree {
                Text("Every feature is free in this version, so Pro doesn't change anything yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Done") { dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, Theme.Spacing.xxs)
            if plan.kind == .autoRenewableSubscription {
                Button("Manage Subscription") { showsManageSubscriptions = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.m)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private func ownedDescription(_ plan: ProProduct) -> String {
        switch plan {
        case .monthly: return "Monthly plan. Thank you for supporting \(Branding.appName)."
        case .annual: return "Yearly plan. Thank you for supporting \(Branding.appName)."
        case .lifetime: return "Lifetime purchase. Thank you for supporting \(Branding.appName)."
        }
    }

    // MARK: - Actions

    private func buy() async {
        switch await purchases.purchase(selection) {
        case .purchased:
            successCount += 1
        case .pending:
            alert = .pending
        case .cancelled:
            break
        case .failed(let message):
            alert = .failed(message)
        }
    }

    private func restore() async {
        switch await purchases.restore() {
        case .restored:
            successCount += 1
        case .nothingToRestore:
            alert = .nothingToRestore
        case .cancelled:
            break
        case .failed(let message):
            alert = .failed(message)
        }
    }
}

// MARK: - Pieces

private enum PaywallAlert {
    case pending
    case nothingToRestore
    case failed(String)

    var title: String {
        switch self {
        case .pending: return "Waiting for Approval"
        case .nothingToRestore: return "Nothing to Restore"
        case .failed: return "Purchase Didn't Go Through"
        }
    }

    var message: String {
        switch self {
        case .pending:
            return "\(Branding.proName) unlocks by itself once the purchase is approved."
        case .nothingToRestore:
            return "This Apple Account has no \(Branding.proName) purchase or active subscription."
        case .failed(let message):
            return message
        }
    }
}

private struct BenefitRow: View {
    let benefit: ProBenefit
    let isHighlighted: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: benefit.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Theme.proGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(benefit.title)
                    .font(.headline)
                Text(benefit.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(isHighlighted ? Theme.Spacing.xs : 0)
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .fill(Color.accentColor.opacity(0.1))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlanCard: View {
    let plan: ProProduct
    let product: Product
    let isSelected: Bool
    let badge: String?
    let offerText: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(plan.title)
                            .font(.headline)
                        if let badge {
                            Text(badge)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Theme.proGradient, in: Capsule())
                        }
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let offerText {
                        Text(offerText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Spacer(minLength: Theme.Spacing.xs)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(product.displayPrice)
                        .font(.headline)
                        .monospacedDigit()
                    if let unit = product.subscription.map({ SubscriptionText.unitName($0.subscriptionPeriod) }) {
                        Text("per \(unit)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(Theme.Spacing.m)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.snappy(duration: 0.2), value: isSelected)
    }

    private var detail: String {
        switch plan {
        case .monthly:
            return "Billed every month"
        case .annual:
            let perMonth = (product.price / 12).formatted(product.priceFormatStyle)
            return "\(perMonth)/month, billed yearly"
        case .lifetime:
            return "One payment, yours to keep"
        }
    }
}

/// Words for subscription periods and offers.
enum SubscriptionText {
    /// "month", "year", "week" or "day", for prices like "$3.99/month".
    static func unitName(_ period: Product.SubscriptionPeriod) -> String {
        period.value == 1 ? singular(period.unit) : periodName(period)
    }

    /// "month", "3 months", "year", "week".
    static func periodName(_ period: Product.SubscriptionPeriod) -> String {
        count(period.value, of: period.unit, alwaysNumber: false)
    }

    /// "1 week free", "$0.99 for the first 3 months" and so on; nil for
    /// offer types this screen doesn't describe.
    static func introductoryOffer(_ offer: Product.SubscriptionOffer) -> String? {
        let total = count(offer.period.value * max(offer.periodCount, 1), of: offer.period.unit, alwaysNumber: true)
        switch offer.paymentMode {
        case .freeTrial:
            return "\(total) free"
        case .payUpFront:
            return "\(offer.displayPrice) for the first \(total)"
        case .payAsYouGo:
            return "\(offer.displayPrice)/\(unitName(offer.period)) for the first \(total)"
        default:
            return nil
        }
    }

    private static func count(_ value: Int, of unit: Product.SubscriptionPeriod.Unit, alwaysNumber: Bool) -> String {
        // StoreKit expresses a week as 7 days in some offers.
        if unit == .day, value % 7 == 0 {
            return count(value / 7, of: .week, alwaysNumber: alwaysNumber)
        }
        let name = singular(unit)
        if value == 1 {
            return alwaysNumber ? "1 \(name)" : name
        }
        return "\(value) \(name)s"
    }

    private static func singular(_ unit: Product.SubscriptionPeriod.Unit) -> String {
        switch unit {
        case .day: return "day"
        case .week: return "week"
        case .month: return "month"
        case .year: return "year"
        @unknown default: return "period"
        }
    }
}
