import Foundation
import SwiftData
import TeleprompterCore

/// A teleprompter script, stored locally with SwiftData.
///
/// Every property has a default value and there are no unique constraints,
/// which keeps the model compatible with CloudKit-backed SwiftData should
/// cloud sync be added later.
@Model
final class Script {
    var id: UUID = UUID()
    var title: String = ""
    var content: String = ""
    /// Cached so lists of long scripts don't re-count words while scrolling.
    var wordCount: Int = 0
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    /// When the script was last opened in the teleprompter.
    var lastPromptedAt: Date?

    init(title: String = "", content: String = "") {
        self.id = UUID()
        self.title = title
        self.content = content
        self.wordCount = ScriptStatistics.countWords(in: content)
        self.createdAt = .now
        self.updatedAt = .now
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return Script.suggestedTitle(for: content) ?? "Untitled Script"
    }

    /// A one-line preview of the content.
    var preview: String {
        let collapsed = content
            .prefix(240)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? "No text yet" : collapsed
    }

    func estimatedDuration(wordsPerMinute: Double) -> TimeInterval {
        ScriptStatistics.estimatedDuration(wordCount: wordCount, wordsPerMinute: wordsPerMinute)
    }

    /// Updates the text and derived fields. Returns false if nothing changed.
    @discardableResult
    func update(title newTitle: String? = nil, content newContent: String? = nil) -> Bool {
        var changed = false
        if let newTitle, newTitle != title {
            title = newTitle
            changed = true
        }
        if let newContent, newContent != content {
            content = newContent
            wordCount = ScriptStatistics.countWords(in: newContent)
            changed = true
        }
        if changed { updatedAt = .now }
        return changed
    }

    /// The first line of `content`, shortened, for use as a default title.
    static func suggestedTitle(for content: String) -> String? {
        guard let firstLine = content
            .split(whereSeparator: \.isNewline)
            .lazy
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        if firstLine.count <= 48 { return firstLine }
        let words = firstLine.split(separator: " ")
        var title = ""
        for word in words {
            if title.count + word.count + 1 > 44 { break }
            title += title.isEmpty ? String(word) : " " + String(word)
        }
        return (title.isEmpty ? String(firstLine.prefix(44)) : title) + "…"
    }
}
