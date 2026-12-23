import SwiftUI
import TeleprompterCore

extension View {
    /// Opens the Pro purchase screen when someone taps a feature their plan
    /// doesn't include. Features are only locked once Pro is on sale, or in
    /// a test build with "Preview Pro Launch" on.
    func proPaywall(_ feature: Binding<PremiumFeature?>) -> some View {
        sheet(item: feature) { feature in
            PaywallView(feature: feature)
        }
    }
}
