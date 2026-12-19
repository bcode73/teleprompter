import SwiftUI
import Observation
import TeleprompterCore

/// Persists `AppPreferences` (teleprompter style, recording options,
/// appearance) to UserDefaults. Changes are saved as soon as they are made.
@MainActor
@Observable
final class PreferencesStore {
    /// Observation is implemented by hand (rather than with a property
    /// observer) so every change is persisted exactly once.
    var preferences: AppPreferences {
        get {
            access(keyPath: \.preferences)
            return storage
        }
        set {
            guard newValue != storage else { return }
            withMutation(keyPath: \.preferences) {
                storage = newValue
            }
            defaults.set(newValue.encoded(), forKey: storageKey)
        }
    }

    @ObservationIgnored private var storage: AppPreferences
    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "app.preferences.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.storage = AppPreferences.decode(from: defaults.data(forKey: storageKey))
    }

    var teleprompter: TeleprompterSettings {
        get { preferences.teleprompter }
        set { preferences.teleprompter = newValue }
    }

    var recording: RecordingSettings {
        get { preferences.recording }
        set { preferences.recording = newValue }
    }

    var colorScheme: ColorScheme? {
        switch preferences.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func resetTeleprompterStyle() {
        var reset = TeleprompterSettings()
        // Keep choices that aren't about how the text looks.
        reset.scrollMode = preferences.teleprompter.scrollMode
        reset.countdown = preferences.teleprompter.countdown
        reset.speechLocaleIdentifier = preferences.teleprompter.speechLocaleIdentifier
        preferences.teleprompter = reset
    }
}
