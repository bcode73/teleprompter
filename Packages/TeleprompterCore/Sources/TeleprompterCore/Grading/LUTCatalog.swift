import Foundation

/// The list of downloadable LUT packs, as published at
/// `<base>/catalog.json` (built by tools/make_lut_packs.py).
///
/// Everything in it comes from the network, so it is checked before the
/// app uses it: unknown versions are refused, file paths must be plain
/// relative paths ending in `.cube`, sizes are capped and every file
/// carries a SHA-256 that the download must match.
public struct LUTCatalog: Codable, Equatable, Sendable {
    /// The catalogue format this app understands.
    public static let supportedVersion = 1
    /// No single LUT file may be larger than this (a 65-point table is about 7 MB).
    public static let maximumFileBytes = 8 * 1024 * 1024
    public static let maximumPacks = 50
    public static let maximumLUTsPerPack = 40

    public var version: Int
    public var packs: [LUTPack]

    public init(version: Int = LUTCatalog.supportedVersion, packs: [LUTPack]) {
        self.version = version
        self.packs = packs
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case unreadable
        case unsupportedVersion(Int)
        case invalidEntry(String)

        public var description: String {
            switch self {
            case .unreadable: return "The LUT list couldn't be read."
            case .unsupportedVersion: return "These LUTs need a newer version of the app."
            case .invalidEntry(let id): return "The LUT list has a bad entry (\(id))."
            }
        }
    }

    /// Decodes and checks a downloaded catalogue. Packs and LUTs with bad
    /// entries make the whole list invalid, so nothing half-checked is shown.
    public static func decode(_ data: Data) throws -> LUTCatalog {
        let catalog: LUTCatalog
        do {
            catalog = try JSONDecoder().decode(LUTCatalog.self, from: data)
        } catch {
            throw Problem.unreadable
        }
        guard catalog.version == supportedVersion else { throw Problem.unsupportedVersion(catalog.version) }
        guard catalog.packs.count <= maximumPacks else { throw Problem.invalidEntry("too many packs") }
        var seen = Set<String>()
        for pack in catalog.packs {
            guard isSafeID(pack.id), !pack.name.isEmpty, !pack.luts.isEmpty,
                  pack.luts.count <= maximumLUTsPerPack, seen.insert(pack.id).inserted else {
                throw Problem.invalidEntry(pack.id)
            }
            for lut in pack.luts {
                guard isSafeID(lut.id), !lut.name.isEmpty, isSafeFile(lut.file),
                      lut.bytes > 0, lut.bytes <= maximumFileBytes,
                      isSHA256(lut.sha256), seen.insert(lut.id).inserted else {
                    throw Problem.invalidEntry(lut.id)
                }
            }
        }
        return catalog
    }

    /// The address of a LUT file, or nil if the path would leave `base`.
    public static func url(for lut: LUTPackItem, base: URL) -> URL? {
        guard isSafeFile(lut.file) else { return nil }
        return lut.file.split(separator: "/").reduce(base) { $0.appendingPathComponent(String($1), isDirectory: false) }
    }

    /// Lowercase letters, digits, `-` and `_`, in up to three `/`-separated parts.
    static func isSafeID(_ id: String) -> Bool {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), id.count <= 120 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
        }
    }

    static func isSafeFile(_ file: String) -> Bool {
        guard file.hasSuffix(".cube") else { return false }
        return isSafeID(String(file.dropLast(5)))
    }

    static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}

public struct LUTPack: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var luts: [LUTPackItem]

    public init(id: String, name: String, summary: String, luts: [LUTPackItem]) {
        self.id = id
        self.name = name
        self.summary = summary
        self.luts = luts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        summary = c.decode(.summary, default: "")
        luts = try c.decode([LUTPackItem].self, forKey: .luts)
    }

    public var totalBytes: Int { luts.reduce(0) { $0 + $1.bytes } }
}

public struct LUTPackItem: Codable, Equatable, Identifiable, Sendable {
    /// Stable across catalogue updates, e.g. `night-street/sodium-glow`.
    public var id: String
    public var name: String
    /// Path below the catalogue's folder.
    public var file: String
    public var bytes: Int
    /// Lowercase hex.
    public var sha256: String
    /// Up to three colours (`#rrggbb`) showing the look on a shadow, a skin
    /// tone and a sky, for the preview before download.
    public var swatch: [String]

    public init(id: String, name: String, file: String, bytes: Int, sha256: String, swatch: [String] = []) {
        self.id = id
        self.name = name
        self.file = file
        self.bytes = bytes
        self.sha256 = sha256
        self.swatch = swatch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        file = try c.decode(String.self, forKey: .file)
        bytes = try c.decode(Int.self, forKey: .bytes)
        sha256 = try c.decode(String.self, forKey: .sha256)
        swatch = c.decode(.swatch, default: [])
    }

    /// The swatch colours as 0...1 RGB, skipping malformed ones.
    public var swatchColors: [RGBVector] {
        swatch.prefix(3).compactMap { hex in
            guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
            return RGBVector(Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
    }
}
