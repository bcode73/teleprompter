import Foundation

/// A colour lookup table read from an Adobe/Resolve `.cube` file.
///
/// Supports 3D tables (`LUT_3D_SIZE`, 2–65) and 1D tables (`LUT_1D_SIZE`,
/// 2–65536), `DOMAIN_MIN`/`DOMAIN_MAX`, `TITLE` and comments. Inputs are the
/// gamma-encoded values the rest of the grading engine works in, which is
/// what creative Rec. 709 LUTs expect.
public struct CubeLUT: Equatable, Sendable {

    public enum Kind: Equatable, Sendable {
        case oneDimensional
        case threeDimensional
    }

    public enum ParseError: Error, Equatable, Sendable, CustomStringConvertible {
        case missingSize
        case unsupportedSize(Int)
        case conflictingSizes
        case wrongNumberOfEntries(expected: Int, found: Int)
        case invalidLine(Int)
        case invalidDomain
        case tooLarge

        public var description: String {
            switch self {
            case .missingSize:
                return "The file has no LUT_3D_SIZE or LUT_1D_SIZE line."
            case .unsupportedSize(let size):
                return "A table size of \(size) is not supported."
            case .conflictingSizes:
                return "The file declares both a 1D and a 3D table."
            case .wrongNumberOfEntries(let expected, let found):
                return "The table should have \(expected) entries but has \(found)."
            case .invalidLine(let line):
                return "Line \(line) could not be read."
            case .invalidDomain:
                return "The input range (DOMAIN_MIN/DOMAIN_MAX) is invalid."
            case .tooLarge:
                return "The file is too large to be a LUT."
            }
        }
    }

    public static let supported3DSizes = 2...65
    public static let supported1DSizes = 2...65_536
    /// Larger files are refused before parsing (a 65³ table is about 7 MB of text).
    public static let maximumFileSize = 16 * 1024 * 1024

    public let title: String?
    public let kind: Kind
    /// Entries per axis (3D) or per channel (1D).
    public let size: Int
    public let domainMin: RGBVector
    public let domainMax: RGBVector
    /// RGB triples, red changing fastest (3D), or one triple per step (1D).
    public let values: [Float]

    public init(title: String?, kind: Kind, size: Int, domainMin: RGBVector = .zero, domainMax: RGBVector = RGBVector(1, 1, 1), values: [Float]) {
        self.title = title
        self.kind = kind
        self.size = size
        self.domainMin = domainMin
        self.domainMax = domainMax
        self.values = values
    }

    // MARK: Parsing

    public init(data: Data) throws {
        guard data.count <= Self.maximumFileSize else { throw ParseError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ParseError.invalidLine(1)
        }
        try self.init(text: text)
    }

    public init(text: String) throws {
        var title: String?
        var size3D: Int?
        var size1D: Int?
        var domainMin = RGBVector.zero
        var domainMax = RGBVector(1, 1, 1)
        var values: [Float] = []
        var lineNumber = 0

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            lineNumber += 1
            var line = Substring(rawLine)
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if let first = trimmed.first, first.isLetter {
                let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
                let keyword = parts[0].uppercased()
                let arguments = parts.dropFirst()
                switch keyword {
                case "TITLE":
                    let rest = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    title = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                case "LUT_3D_SIZE":
                    guard let value = arguments.first.flatMap({ Int($0) }) else { throw ParseError.invalidLine(lineNumber) }
                    size3D = value
                case "LUT_1D_SIZE":
                    guard let value = arguments.first.flatMap({ Int($0) }) else { throw ParseError.invalidLine(lineNumber) }
                    size1D = value
                case "DOMAIN_MIN", "DOMAIN_MAX":
                    let numbers = arguments.compactMap { Double($0) }
                    guard numbers.count == 3 else { throw ParseError.invalidLine(lineNumber) }
                    let vector = RGBVector(numbers[0], numbers[1], numbers[2])
                    if keyword == "DOMAIN_MIN" { domainMin = vector } else { domainMax = vector }
                case "LUT_1D_INPUT_RANGE", "LUT_3D_INPUT_RANGE":
                    let numbers = arguments.compactMap { Double($0) }
                    guard numbers.count == 2 else { throw ParseError.invalidLine(lineNumber) }
                    domainMin = RGBVector(numbers[0], numbers[0], numbers[0])
                    domainMax = RGBVector(numbers[1], numbers[1], numbers[1])
                default:
                    // Other keywords (e.g. LUT_IN_VIDEO_RANGE) carry no table data.
                    continue
                }
                continue
            }

            var triple: [Float] = []
            triple.reserveCapacity(3)
            for part in trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                guard let number = Float(part), number.isFinite else { throw ParseError.invalidLine(lineNumber) }
                triple.append(number)
            }
            guard triple.count == 3 else { throw ParseError.invalidLine(lineNumber) }
            values.append(contentsOf: triple)
        }

        let kind: Kind
        let size: Int
        switch (size3D, size1D) {
        case (let s?, nil):
            guard Self.supported3DSizes.contains(s) else { throw ParseError.unsupportedSize(s) }
            kind = .threeDimensional
            size = s
        case (nil, let s?):
            guard Self.supported1DSizes.contains(s) else { throw ParseError.unsupportedSize(s) }
            kind = .oneDimensional
            size = s
        case (nil, nil):
            throw ParseError.missingSize
        case (_?, _?):
            throw ParseError.conflictingSizes
        }
        let expected = kind == .threeDimensional ? size * size * size : size
        guard values.count == expected * 3 else {
            throw ParseError.wrongNumberOfEntries(expected: expected, found: values.count / 3)
        }
        guard domainMax.r > domainMin.r, domainMax.g > domainMin.g, domainMax.b > domainMin.b else {
            throw ParseError.invalidDomain
        }
        self.init(title: title?.isEmpty == true ? nil : title, kind: kind, size: size, domainMin: domainMin, domainMax: domainMax, values: values)
    }

    // MARK: Sampling

    /// The table's output for a colour (trilinear for 3D, linear per channel
    /// for 1D), clamped to 0...1.
    public func sample(_ input: RGBVector) -> RGBVector {
        let maxIndex = Double(size - 1)
        func position(_ value: Double, _ low: Double, _ high: Double) -> Double {
            ((value - low) / (high - low)).clamped(to: 0...1) * maxIndex
        }
        let x = position(input.r, domainMin.r, domainMax.r)
        let y = position(input.g, domainMin.g, domainMax.g)
        let z = position(input.b, domainMin.b, domainMax.b)

        switch kind {
        case .oneDimensional:
            func channel(_ t: Double, _ offset: Int) -> Double {
                let i0 = Int(t.rounded(.down))
                let i1 = min(i0 + 1, size - 1)
                let f = t - Double(i0)
                let a = Double(values[i0 * 3 + offset]), b = Double(values[i1 * 3 + offset])
                return a + (b - a) * f
            }
            return RGBVector(channel(x, 0), channel(y, 1), channel(z, 2)).clamped(to: 0...1)

        case .threeDimensional:
            let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down)), z0 = Int(z.rounded(.down))
            let x1 = min(x0 + 1, size - 1), y1 = min(y0 + 1, size - 1), z1 = min(z0 + 1, size - 1)
            let fx = x - Double(x0), fy = y - Double(y0), fz = z - Double(z0)
            func value(_ xi: Int, _ yi: Int, _ zi: Int) -> RGBVector {
                let i = ((zi * size + yi) * size + xi) * 3
                return RGBVector(Double(values[i]), Double(values[i + 1]), Double(values[i + 2]))
            }
            func lerp(_ a: RGBVector, _ b: RGBVector, _ t: Double) -> RGBVector { a * (1 - t) + b * t }
            let c00 = lerp(value(x0, y0, z0), value(x1, y0, z0), fx)
            let c10 = lerp(value(x0, y1, z0), value(x1, y1, z0), fx)
            let c01 = lerp(value(x0, y0, z1), value(x1, y0, z1), fx)
            let c11 = lerp(value(x0, y1, z1), value(x1, y1, z1), fx)
            return lerp(lerp(c00, c10, fy), lerp(c01, c11, fy), fz).clamped(to: 0...1)
        }
    }

    /// True when the table leaves colours (nearly) unchanged.
    public var isIdentity: Bool {
        let steps = [0.0, 0.25, 0.5, 0.75, 1.0]
        for r in steps { for g in steps { for b in steps {
            let input = domainMin + RGBVector((domainMax.r - domainMin.r) * r, (domainMax.g - domainMin.g) * g, (domainMax.b - domainMin.b) * b)
            let output = sample(input)
            let expected = input.clamped(to: 0...1)
            if abs(output.r - expected.r) > 0.002 || abs(output.g - expected.g) > 0.002 || abs(output.b - expected.b) > 0.002 { return false }
        } } }
        return true
    }
}

/// An imported LUT as the library lists it. The table itself is stored as a
/// file by the app and loaded when a look uses it.
public struct ImportedLUT: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var importedAt: Date
    /// For a LUT downloaded from a pack, its catalogue ID
    /// (`LUTPackItem.id`); nil for files the user imported.
    public var sourceID: String?

    public init(id: UUID = UUID(), name: String, importedAt: Date = Date(), sourceID: String? = nil) {
        self.id = id
        self.name = name
        self.importedAt = importedAt
        self.sourceID = sourceID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = c.decode(.name, default: "LUT")
        importedAt = c.decode(.importedAt, default: Date())
        sourceID = (try? c.decodeIfPresent(String.self, forKey: .sourceID)) ?? nil
    }
}

/// A loaded LUT attached to a resolved look. Imported tables never change
/// after import, so two references to the same ID are the same table.
public struct AppliedLUT: Hashable, Sendable {
    public let id: UUID
    public let lut: CubeLUT

    public init(id: UUID, lut: CubeLUT) {
        self.id = id
        self.lut = lut
    }

    public static func == (lhs: AppliedLUT, rhs: AppliedLUT) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
