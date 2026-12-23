import Foundation

/// The product's names, read from the app bundle so the app can be renamed
/// in one place: the `APP_DISPLAY_NAME` build setting (Teleprompter target,
/// Build Settings), which also fills in the home-screen name and the
/// privacy messages in Info.plist.
enum Branding {
    /// The name on the home screen and in messages.
    static var appName: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? "Lumacue"
    }

    /// The name of the paid tier.
    static var proName: String { "\(appName) Pro" }

    /// Terms for Pro purchases: Apple's standard licence agreement, unless
    /// you publish your own and set it as the app's licence agreement in
    /// App Store Connect.
    static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// Where the downloadable LUT packs live: `catalog.json` and the
    /// `.cube` files below it (an R2 bucket served by the website's
    /// Worker; see site/README.md).
    static let lutPacksURL = URL(string: "https://lumacue.samsec-studio.com/luts/v1/")!

    /// The privacy policy linked from the purchase screen: the
    /// `PRIVACY_POLICY_URL` build setting. Nil (and no link shown) while
    /// it's empty. App Review requires one for apps that sell subscriptions.
    static var privacyPolicyURL: URL? {
        guard let value = Bundle.main.infoDictionary?["LumacuePrivacyPolicyURL"] as? String,
              !value.isEmpty,
              let url = URL(string: value),
              url.scheme == "https"
        else { return nil }
        return url
    }
}
