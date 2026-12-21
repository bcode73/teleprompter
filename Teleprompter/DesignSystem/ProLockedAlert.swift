import SwiftUI
import TeleprompterCore

extension View {
    /// The alert shown when someone taps a feature their plan doesn't
    /// include. Payments aren't live, so this appears only in freemium mode
    /// or with the debug "Simulate Free Tier" switch.
    func proLockedAlert(_ feature: Binding<PremiumFeature?>) -> some View {
        alert(
            "Included with Pro",
            isPresented: Binding(
                get: { feature.wrappedValue != nil },
                set: { if !$0 { feature.wrappedValue = nil } }
            ),
            presenting: feature.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { feature in
            Text("\(feature.title) is part of \(Branding.proName).")
        }
    }
}
