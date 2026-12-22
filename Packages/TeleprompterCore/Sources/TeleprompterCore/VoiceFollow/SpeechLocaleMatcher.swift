import Foundation

/// Picks the speech recognition language to use for a device locale.
///
/// Apple's recogniser supports a fixed list of locales such as `en-US` and
/// `en-GB`. A device set to a region outside that list (English with the
/// region Nigeria is `en_NG`), or one whose identifier carries extra tags
/// (`en_US@rg=gbzzzz`), has no exact match, so the closest supported locale
/// for the same language is used instead.
public enum SpeechLocaleMatcher {

    /// The language and region of a locale identifier, in the forms used by
    /// both `Locale.identifier` (`en_NG`, `zh-Hans_CN@calendar=...`) and
    /// `SFSpeechRecognizer.supportedLocales()` (`en-NG`, `zh-CN`).
    public struct Parts: Equatable, Sendable {
        public var language: String
        public var region: String?
    }

    public static func parts(of identifier: String) -> Parts? {
        let base = identifier.split(separator: "@", maxSplits: 1).first.map(String.init) ?? identifier
        let pieces = base.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        guard let first = pieces.first, (2...3).contains(first.count), first.allSatisfy(\.isLetter) else { return nil }
        // Skip a script (Hans, Latn); a region is 2 letters or 3 digits.
        let region = pieces.dropFirst().first { piece in
            (piece.count == 2 && piece.allSatisfy(\.isLetter)) || (piece.count == 3 && piece.allSatisfy(\.isNumber))
        }
        return Parts(language: first.lowercased(), region: region?.uppercased())
    }

    /// The best of `available` for `requested`, or nil if none has the same
    /// language.
    ///
    /// Order of preference: the same language and region; a locale the user
    /// lists in their preferred languages (`Locale.preferredLanguages`); the
    /// language's usual region (`likelyRegion`); then the first by
    /// identifier, so the choice is stable.
    public static func bestMatch(
        for requested: String,
        available: [String],
        preferred: [String] = [],
        likelyRegion: String? = nil
    ) -> String? {
        guard let wanted = parts(of: requested) else { return nil }
        let sameLanguage = available
            .compactMap { id in parts(of: id).map { (id, $0) } }
            .filter { $0.1.language == wanted.language }
            .sorted { $0.0 < $1.0 }
        guard !sameLanguage.isEmpty else { return nil }

        if let region = wanted.region, let exact = sameLanguage.first(where: { $0.1.region == region }) {
            return exact.0
        }
        for preferredID in preferred {
            guard let preferredParts = parts(of: preferredID),
                  preferredParts.language == wanted.language,
                  let region = preferredParts.region,
                  let match = sameLanguage.first(where: { $0.1.region == region }) else { continue }
            return match.0
        }
        if let likelyRegion = likelyRegion?.uppercased(),
           let match = sameLanguage.first(where: { $0.1.region == likelyRegion }) {
            return match.0
        }
        if let noRegion = sameLanguage.first(where: { $0.1.region == nil }) {
            return noRegion.0
        }
        return sameLanguage[0].0
    }
}
