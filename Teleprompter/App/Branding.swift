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

    /// The name of the paid tier, once payments are switched on.
    static var proName: String { "\(appName) Pro" }
}
