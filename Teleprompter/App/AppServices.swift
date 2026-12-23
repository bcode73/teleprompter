import Foundation
import SwiftData
import TeleprompterCore

/// Long-lived app services, created once at launch and shared through the
/// SwiftUI environment.
@MainActor
final class AppServices {
    let preferences: PreferencesStore
    let recordings: RecordingLibrary
    let photos: PhotoLibrary
    let permissions: PermissionCenter
    let entitlements: EntitlementStore
    let purchases: PurchaseStore
    let looks: LooksStore
    let modelContainer: ModelContainer
    /// Set when the script database could not be opened and the app fell back
    /// to temporary in-memory storage.
    let storageWarning: String?

    init() {
        preferences = PreferencesStore()
        recordings = RecordingLibrary()
        photos = PhotoLibrary()
        permissions = PermissionCenter()
        // Every feature is free while `EntitlementStore.monetizationMode` is
        // `.allFeaturesFree`; purchases are read from StoreKit regardless,
        // so test builds can try buying Pro in Apple's sandbox.
        entitlements = EntitlementStore(provider: StoreKitEntitlementProvider())
        purchases = PurchaseStore(entitlements: entitlements)
        looks = LooksStore()

        let schema = Schema([Script.self])
        do {
            modelContainer = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema))
            storageWarning = nil
        } catch {
            // Never crash on launch: keep the app usable and explain the problem.
            // swiftlint:disable:next force_try
            modelContainer = try! ModelContainer(
                for: schema,
                configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            )
            storageWarning = "Your scripts couldn't be loaded (\(error.localizedDescription)). New scripts won't be saved until the app is restarted."
        }
    }
}
