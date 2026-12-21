import Foundation

/// Metadata for a video recorded by the app. The video file itself lives in
/// Documents/Recordings so it is also visible in the Files app.
struct RecordingItem: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var fileName: String
    var createdAt: Date
    var duration: TimeInterval
    var pixelWidth: Int
    var pixelHeight: Int
    var frameRate: Int
    var fileSize: Int64
    var scriptTitle: String?
    var savedToPhotos: Bool

    var resolutionDescription: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "Unknown" }
        let shortSide = min(pixelWidth, pixelHeight)
        let label: String
        switch shortSide {
        case 2000...: label = "4K"
        case 1000...: label = "1080p"
        case 700...: label = "720p"
        default: label = "\(shortSide)p"
        }
        return frameRate > 0 ? "\(label) · \(frameRate) fps" : label
    }

    var isPortrait: Bool { pixelHeight > pixelWidth }
}
