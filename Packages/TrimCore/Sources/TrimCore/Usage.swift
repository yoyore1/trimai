import Foundation

/// What the plan includes, in minutes of footage.
public struct PlanTerms: Hashable, Sendable {
    public let trialMinutes: Int
    public let weeklyMinutes: Int
    /// For the month and for every month of the year.
    public let monthlyMinutes: Int

    public init(trialMinutes: Int, weeklyMinutes: Int, monthlyMinutes: Int) {
        self.trialMinutes = trialMinutes
        self.weeklyMinutes = weeklyMinutes
        self.monthlyMinutes = monthlyMinutes
    }

    public func minutes(for length: PlanLength) -> Int { length == .week ? weeklyMinutes : monthlyMinutes }
}

/// How long one payment lasts.
public enum PlanLength: String, Codable, CaseIterable, Sendable { case week, month, year }

/// The plan as the App Store last reported it.
public struct Plan: Hashable, Codable, Sendable {
    public enum Status: String, Codable, Sendable {
        case none, active
        /// Won't renew, but still paid for.
        case cancelled
        /// Apple is retrying the payment and asks that access continues.
        case gracePeriod
        case paymentFailed, expired, refunded
    }

    public let status: Status
    public let isTrial: Bool
    public let periodStart: Date?
    public let periodEnd: Date?
    /// Nil in plans noted down before there was a choice. Those were all months.
    public let length: PlanLength?

    public init(status: Status, isTrial: Bool = false, length: PlanLength? = nil, periodStart: Date? = nil, periodEnd: Date? = nil) {
        self.status = status
        self.isTrial = isTrial
        self.length = length
        self.periodStart = periodStart
        self.periodEnd = periodEnd
    }

    public static let none = Plan(status: .none)

    /// Whether new footage can be processed. Finished projects and saved files never need this.
    public func isUsable(at date: Date) -> Bool {
        switch status {
        case .active, .cancelled: periodEnd.map { $0 > date } ?? false
        case .gracePeriod: true
        case .none, .paymentFailed, .expired, .refunded: false
        }
    }

    public func allowance(_ terms: PlanTerms, at date: Date) -> Allowance? {
        guard isUsable(at: date), let periodStart else { return nil }
        let minutes = isTrial ? terms.trialMinutes : terms.minutes(for: length ?? .month)
        let since = length == .year && !isTrial ? Self.monthStart(in: periodStart, at: date) : periodStart
        return Allowance(limit: .seconds(Int64(minutes) * 60), since: since)
    }

    /// A year is paid for at once, but its minutes start again every month, on the day it was bought.
    private static func monthStart(in periodStart: Date, at date: Date) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let months = calendar.dateComponents([.month], from: periodStart, to: date).month ?? 0
        return calendar.date(byAdding: .month, value: max(months, 0), to: periodStart) ?? periodStart
    }
}

public struct Allowance: Hashable, Sendable {
    public let limit: MediaTime
    public let since: Date

    public init(limit: MediaTime, since: Date) {
        self.limit = limit
        self.since = since
    }
}

/// Part of one recording. The fingerprint follows the recording, not the project it was used in.
public struct SourceSpan: Hashable, Codable, Sendable {
    public let fingerprint: String
    public let range: MediaRange

    public init(fingerprint: String, range: MediaRange) {
        self.fingerprint = fingerprint
        self.range = range
    }
}

public struct UsageEntry: Hashable, Codable, Sendable {
    public enum State: String, Codable, Sendable { case reserved, settled, released }

    /// The job this belongs to. Trying the same job again finds this entry instead of charging twice.
    public let id: String
    /// Only footage that was new when it was reserved.
    public let spans: [SourceSpan]
    public let date: Date
    public internal(set) var state: State

    public var duration: MediaTime { spans.reduce(.zero) { $0 + $1.range.duration } }
}

public enum UsageError: Error, Equatable, Sendable {
    case needsPlan
    case notEnough(needed: MediaTime, left: MediaTime)
}

/// Counts each filmed minute once, however many times it is edited, retried or exported.
public struct UsageLedger: Hashable, Codable, Sendable {
    /// A reservation this old belongs to a job that never came back.
    static let reservationLife: TimeInterval = 24 * 60 * 60

    public private(set) var entries: [UsageEntry] = []

    public init() {}

    /// The parts of a job that haven't been counted before.
    public func newSpans(in requested: [SourceSpan]) -> [SourceSpan] {
        let counted = entries.filter { $0.state != .released }.flatMap(\.spans)
        var result: [SourceSpan] = []
        for span in requested {
            let known = (counted + result).filter { $0.fingerprint == span.fingerprint }.map(\.range)
            result += span.range.removing(known).map { SourceSpan(fingerprint: span.fingerprint, range: $0) }
        }
        return result
    }

    public func cost(of requested: [SourceSpan]) -> MediaTime {
        newSpans(in: requested).reduce(.zero) { $0 + $1.range.duration }
    }

    public func used(in allowance: Allowance) -> MediaTime {
        entries.filter { $0.state != .released && $0.date >= allowance.since }.reduce(.zero) { $0 + $1.duration }
    }

    public func left(in allowance: Allowance) -> MediaTime {
        max(.zero, allowance.limit - used(in: allowance))
    }

    /// Sets minutes aside before any work starts.
    public mutating func reserve(_ id: String, spans: [SourceSpan], allowance: Allowance?, now: Date) throws {
        releaseAbandoned(now: now)
        if let index = entries.firstIndex(where: { $0.id == id }) {
            if entries[index].state != .released { return }
            entries.remove(at: index)
        }
        let new = newSpans(in: spans)
        let needed = new.reduce(MediaTime.zero) { $0 + $1.range.duration }
        guard needed > .zero else { return }
        guard let allowance else { throw UsageError.needsPlan }
        let left = left(in: allowance)
        guard needed <= left else { throw UsageError.notEnough(needed: needed, left: left) }
        entries.append(UsageEntry(id: id, spans: new, date: now, state: .reserved))
    }

    /// The creator has a usable cut.
    public mutating func settle(_ id: String) { change(id, to: .settled) }

    /// The job failed or was cancelled, so it costs nothing.
    public mutating func release(_ id: String) { change(id, to: .released) }

    private mutating func change(_ id: String, to state: UsageEntry.State) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].state == .reserved else { return }
        entries[index].state = state
    }

    private mutating func releaseAbandoned(now: Date) {
        for index in entries.indices where entries[index].state == .reserved
            && now.timeIntervalSince(entries[index].date) > Self.reservationLife {
            entries[index].state = .released
        }
    }
}
