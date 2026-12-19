import Foundation

/// Features that may become part of a paid tier in the future.
///
/// Nothing that ships today is listed here: script management, the
/// teleprompter, voice follow, recording and the video library are core
/// features and never consult entitlements. When a premium feature is built,
/// add its case here and gate only that feature's entry point with
/// `EntitlementProviding.isUnlocked(_:)`.
public enum PremiumFeature: String, CaseIterable, Codable, Sendable {
    case advancedVoiceFollow
    case customFontsAndThemes
    case advancedVideoControls
    case recordingLayouts
    case aiScriptAssistant
    case cloudSync

    public var title: String {
        switch self {
        case .advancedVoiceFollow: return "Advanced Voice Follow"
        case .customFontsAndThemes: return "Custom Fonts & Themes"
        case .advancedVideoControls: return "Advanced Video Controls"
        case .recordingLayouts: return "Recording Layouts"
        case .aiScriptAssistant: return "AI Script Assistant"
        case .cloudSync: return "Cloud Script Sync"
        }
    }
}

/// The user's current access level.
public enum AccessTier: String, Codable, Sendable {
    case free
    case premium
}

/// Source of truth for which premium features are unlocked.
///
/// The app talks to this protocol only. Today it is backed by
/// `FreeEntitlementProvider`; a StoreKit 2 implementation can be swapped in
/// without touching feature code.
public protocol EntitlementProviding: Sendable {
    /// Re-reads entitlements (e.g. from StoreKit's current entitlements).
    func currentTier() async -> AccessTier
    /// Features unlocked for a given tier.
    func unlockedFeatures(for tier: AccessTier) -> Set<PremiumFeature>
}

extension EntitlementProviding {
    public func unlockedFeatures(for tier: AccessTier) -> Set<PremiumFeature> {
        switch tier {
        case .free: return []
        case .premium: return Set(PremiumFeature.allCases)
        }
    }
}

/// The provider used while the app is entirely free: every user is on the
/// free tier, which includes every feature that currently exists.
public struct FreeEntitlementProvider: EntitlementProviding {
    public init() {}
    public func currentTier() async -> AccessTier { .free }
}
