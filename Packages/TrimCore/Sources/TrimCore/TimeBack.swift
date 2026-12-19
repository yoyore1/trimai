import Foundation

/// The creator's own estimate of their editing week. Every time-saving screen reads from this one value.
public struct EditingEstimate: Hashable, Codable, Sendable {
    public static let videoLimits = 1...30
    public static let minuteLimits = 5...180

    public let videosPerWeek: Int
    public let minutesPerVideo: Int
    /// A scenario the creator picks, not a promise. Always less than the time an edit takes now.
    public let minutesSaved: Int

    public init(videosPerWeek: Int, minutesPerVideo: Int, minutesSaved: Int? = nil) {
        self.videosPerWeek = min(max(videosPerWeek, Self.videoLimits.lowerBound), Self.videoLimits.upperBound)
        let minutes = min(max(minutesPerVideo, Self.minuteLimits.lowerBound), Self.minuteLimits.upperBound)
        self.minutesPerVideo = minutes
        self.minutesSaved = min(max(minutesSaved ?? Self.suggestedSaving(for: minutes), 0), minutes - 1)
    }

    public static let example = EditingEstimate(videosPerWeek: 5, minutesPerVideo: 90, minutesSaved: 30)

    /// About a third, rounded down to an easy number.
    public static func suggestedSaving(for minutes: Int) -> Int {
        let third = minutes / 3
        return minutes < 15 ? third : third / 5 * 5
    }

    public static func savingStep(for minutes: Int) -> Int { minutes < 15 ? 1 : 5 }

    public var weeklyMinutes: Double { Double(videosPerWeek * minutesPerVideo) }
    public var savedPerWeek: Double { Double(videosPerWeek * minutesSaved) }
    public var savedPerYear: Double { savedPerWeek * 52 }
    public var savedPerMonth: Double { savedPerYear / 12 }
    public var hasSaving: Bool { minutesSaved > 0 }
}

public enum TimeText {
    /// "7h 30m", "45m" or "130h", for a number of minutes.
    public static func short(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        let (hours, rest) = (total / 60, total % 60)
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// "7½ hours", "3h 45m", "45 min" or "1 hour", for the big numbers.
    public static func big(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        let (hours, rest) = (total / 60, total % 60)
        if hours == 0 { return "\(rest) min" }
        switch rest {
        case 0: return count(hours, "hour")
        case 30: return "\(hours)½ hours"
        default: return "\(hours)h \(rest)m"
        }
    }

    /// "130 hours", for the year reveal.
    public static func hours(minutes: Double) -> String {
        let hours = Int((minutes / 60).rounded(.down))
        return hours == 0 ? count(Int(minutes.rounded()), "minute") : count(hours, "hour")
    }

    /// "5 full days and 10 hours". Nil below a full day, where the hours already say it best.
    public static func fullDays(minutes: Double) -> String? {
        let hours = Int((minutes / 60).rounded(.down))
        guard hours >= 24 else { return nil }
        let days = count(hours / 24, "full day")
        return hours % 24 == 0 ? days : "\(days) and \(count(hours % 24, "hour"))"
    }

    /// "0:13" or "1:04:09".
    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int((seconds + 0.001).rounded(.down)))
        func padded(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? "\(hours):\(padded(minutes)):\(padded(rest))" : "\(minutes):\(padded(rest))"
    }

    public static func clock(_ time: MediaTime) -> String { clock(time.seconds) }

    public static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }
}
