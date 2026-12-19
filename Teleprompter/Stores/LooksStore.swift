import Foundation
import Observation
import TeleprompterCore

/// Favourite presets and saved custom looks, persisted to UserDefaults on
/// this device only.
@MainActor
@Observable
final class LooksStore {
    var library: LookLibrary {
        get {
            access(keyPath: \.library)
            return storage
        }
        set {
            guard newValue != storage else { return }
            withMutation(keyPath: \.library) {
                storage = newValue
            }
            defaults.set(newValue.encoded(), forKey: storageKey)
        }
    }

    @ObservationIgnored private var storage: LookLibrary
    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "looks.library.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.storage = LookLibrary.decode(from: defaults.data(forKey: storageKey))
    }

    var customPresets: [CustomPreset] { library.customPresets }

    func isFavorite(_ preset: LookPreset) -> Bool {
        library.isFavorite(preset.id)
    }

    func toggleFavorite(_ preset: LookPreset) {
        library.toggleFavorite(preset.id)
    }

    @discardableResult
    func saveCustomPreset(named name: String, from selection: LookSelection) -> CustomPreset? {
        library.saveCustomPreset(named: name, from: selection)
    }

    func renameCustomPreset(_ preset: CustomPreset, to name: String) {
        library.renameCustomPreset(id: preset.id, to: name)
    }

    func deleteCustomPreset(_ preset: CustomPreset) {
        library.deleteCustomPreset(id: preset.id)
    }

    func resolve(_ selection: LookSelection) -> ResolvedLook? {
        library.validated(selection).resolve(customPresets: library.customPresets)
    }

    func title(for selection: LookSelection) -> String {
        library.validated(selection).title(customPresets: library.customPresets)
    }
}
