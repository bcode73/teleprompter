import Foundation

public enum DurationFormatting {

    /// A clock-style duration: "0:07", "12:30", "1:02:03".
    public static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// A short spoken-length estimate: "< 1 min", "45 sec", "2 min 30 sec", "1 hr 5 min".
    public static func approximate(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 sec" }
        let total = Int(seconds.rounded())
        if total < 60 { return "\(max(total, 1)) sec" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) hr \(minutes) min" : "\(hours) hr"
        }
        // Round to the nearest 5 seconds; precision beyond that is noise.
        let roundedSeconds = Int((Double(secs) / 5).rounded()) * 5
        if roundedSeconds == 0 { return "\(minutes) min" }
        if roundedSeconds == 60 { return "\(minutes + 1) min" }
        return "\(minutes) min \(roundedSeconds) sec"
    }

    /// A file size: "850 KB", "12.4 MB", "1.2 GB".
    public static func fileSize(_ bytes: Int64) -> String {
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        var value = Double(max(0, bytes))
        var unit = 0
        while value >= 1000, unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        if unit == 0 { return "\(Int(value)) bytes" }
        if value >= 100 || unit == 1 { return "\(Int(value.rounded())) \(units[unit])" }
        return String(format: "%.1f", value) + " " + units[unit]
    }
}
