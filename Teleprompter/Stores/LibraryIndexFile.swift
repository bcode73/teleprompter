import Foundation

/// Reads a library's JSON index without ever losing the user's data to a
/// decoding problem: one bad entry is skipped instead of failing the whole
/// list, and a file that can't be read at all is moved aside (kept next to
/// the index with a `.unreadable` suffix) before the library writes a new one.
enum LibraryIndexFile {
    static func read<Item: Decodable>(_ type: Item.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) -> [Item] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let entries = try? decoder.decode([Lossy<Item>].self, from: data) {
            return entries.compactMap(\.value)
        }
        let backup = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: url, to: backup)
        return []
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
}
