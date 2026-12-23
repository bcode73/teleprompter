import Foundation
import Observation
import TeleprompterCore

/// Favourite presets, recently used looks, saved custom looks and imported
/// LUTs, persisted on this device only (the library in UserDefaults, LUT
/// tables as files). Shared by the photo and video tools.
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
    let luts: LUTStore

    init(defaults: UserDefaults = .standard, storageKey: String = "looks.library.v1", luts: LUTStore = LUTStore()) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.luts = luts
        self.storage = LookLibrary.decode(from: defaults.data(forKey: storageKey))
    }

    var customPresets: [CustomPreset] { library.customPresets }

    func isFavorite(_ preset: LookPreset) -> Bool {
        library.isFavorite(preset.id)
    }

    func toggleFavorite(_ preset: LookPreset) {
        library.toggleFavorite(preset.id)
    }

    /// Records that a look was used for a photo, recording or export.
    func noteUsed(_ selection: LookSelection) {
        library.noteUsed(selection)
    }

    // MARK: Custom presets

    @discardableResult
    func saveCustomPreset(named name: String, from selection: LookSelection) -> CustomPreset? {
        library.saveCustomPreset(named: name, from: selection)
    }

    @discardableResult
    func duplicate(_ preset: LookPreset) -> CustomPreset? {
        library.duplicatePreset(id: preset.id)
    }

    @discardableResult
    func duplicate(_ preset: CustomPreset) -> CustomPreset? {
        library.duplicateCustomPreset(id: preset.id)
    }

    /// Saves a custom look's adjustments into it; returns the selection to use.
    func updateCustomPreset(from selection: LookSelection) -> LookSelection {
        library.updateCustomPreset(from: selection)
    }

    func renameCustomPreset(_ preset: CustomPreset, to name: String) {
        library.renameCustomPreset(id: preset.id, to: name)
    }

    func deleteCustomPreset(_ preset: CustomPreset) {
        library.deleteCustomPreset(id: preset.id)
    }

    // MARK: LUTs

    /// Imports a `.cube` file and lists it in the library.
    @discardableResult
    func importLUT(from url: URL) throws -> ImportedLUT {
        guard library.canImportMoreLUTs else { throw LUTStore.ImportError.libraryFull }
        let id = UUID()
        let result = try luts.importFile(at: url, id: id)
        guard let imported = library.addImportedLUT(named: result.name, id: id) else {
            luts.delete(id)
            throw LUTStore.ImportError.libraryFull
        }
        return imported
    }

    /// Stores a downloaded pack LUT (already checked against its catalogue
    /// entry) and lists it in the library under the pack's name for it.
    /// Returns the existing copy if it was downloaded before.
    @discardableResult
    func importDownloadedLUT(_ data: Data, item: LUTPackItem) throws -> ImportedLUT {
        if let existing = library.importedLUT(fromSource: item.id) { return existing }
        guard library.canImportMoreLUTs else { throw LUTStore.ImportError.libraryFull }
        let id = UUID()
        try luts.store(data, id: id)
        guard let imported = library.addImportedLUT(named: item.name, id: id, sourceID: item.id) else {
            luts.delete(id)
            throw LUTStore.ImportError.libraryFull
        }
        return imported
    }

    func renameLUT(_ lut: ImportedLUT, to name: String) {
        library.renameImportedLUT(id: lut.id, to: name)
    }

    func deleteLUT(_ lut: ImportedLUT) {
        library.deleteImportedLUT(id: lut.id)
        luts.delete(lut.id)
    }

    // MARK: Resolving

    func resolve(_ selection: LookSelection) -> ResolvedLook? {
        let luts = self.luts
        return library.resolve(selection) { luts.load($0) }
    }

    func title(for selection: LookSelection) -> String {
        library.title(for: selection)
    }
}
