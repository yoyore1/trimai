import Foundation

/// An exact media timestamp. Fractions avoid the drift that floating-point seconds add at joins.
public struct MediaTime: Hashable, Comparable, Codable, Sendable {
    public let value: Int64
    public let timescale: Int64

    public static let zero = MediaTime(value: 0, timescale: 1)

    /// Always stored in lowest terms, so equal times have equal storage and equal hashes.
    public init(value: Int64, timescale: Int64) {
        precondition(timescale > 0, "A timescale must be positive")
        let divisor = Int64(Self.gcd(value.magnitude, timescale.magnitude))
        self.value = value / divisor
        self.timescale = timescale / divisor
    }

    public static func seconds(_ seconds: Int64) -> MediaTime { .init(value: seconds, timescale: 1) }
    public static func milliseconds(_ ms: Int64) -> MediaTime { .init(value: ms, timescale: 1000) }

    /// For times that start out as decimals, such as a finger on a timeline.
    public init(rounding seconds: Double) { self = .milliseconds(Int64((seconds * 1000).rounded())) }

    /// For display and interface maths only. Never store the result as an edit.
    public var seconds: Double { Double(value) / Double(timescale) }

    public static func + (a: MediaTime, b: MediaTime) -> MediaTime {
        let (x, y, scale) = common(a, b)
        return MediaTime(value: x + y, timescale: scale)
    }

    public static func - (a: MediaTime, b: MediaTime) -> MediaTime {
        let (x, y, scale) = common(a, b)
        return MediaTime(value: x - y, timescale: scale)
    }

    public static func += (a: inout MediaTime, b: MediaTime) { a = a + b }

    public static func < (a: MediaTime, b: MediaTime) -> Bool {
        let (x, y, _) = common(a, b)
        return x < y
    }

    private static func common(_ a: MediaTime, _ b: MediaTime) -> (Int64, Int64, Int64) {
        if a.timescale == b.timescale { return (a.value, b.value, a.timescale) }
        let divisor = Int64(gcd(a.timescale.magnitude, b.timescale.magnitude))
        let scale = a.timescale / divisor * b.timescale
        return (a.value * (scale / a.timescale), b.value * (scale / b.timescale), scale)
    }

    private static func gcd(_ a: UInt64, _ b: UInt64) -> UInt64 {
        var (x, y) = (a, b)
        while y != 0 { (x, y) = (y, x % y) }
        return max(x, 1)
    }

    private enum CodingKeys: String, CodingKey { case value, timescale }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let scale = try box.decode(Int64.self, forKey: .timescale)
        guard scale > 0 else {
            throw DecodingError.dataCorruptedError(forKey: .timescale, in: box,
                                                   debugDescription: "Timescale must be positive")
        }
        self.init(value: try box.decode(Int64.self, forKey: .value), timescale: scale)
    }
}

/// A half-open span: `start` is included and `end` is not.
public struct MediaRange: Hashable, Codable, Sendable {
    public let start: MediaTime
    public let end: MediaTime

    public init(start: MediaTime, end: MediaTime) {
        self.start = start
        self.end = end
    }

    public var duration: MediaTime { end - start }
    public var isValid: Bool { start >= .zero && end > start }

    public func contains(_ time: MediaTime) -> Bool { time >= start && time < end }
    public func contains(_ other: MediaRange) -> Bool { other.start >= start && other.end <= end }
    public func overlaps(_ other: MediaRange) -> Bool { start < other.end && other.start < end }

    public func clamped(to limits: MediaRange) -> MediaRange? {
        let result = MediaRange(start: max(start, limits.start), end: min(end, limits.end))
        return result.start < result.end ? result : nil
    }

    /// What is left after cutting these parts out. The parts can be in any order.
    public func removing(_ parts: [MediaRange]) -> [MediaRange] {
        var pieces: [MediaRange] = []
        var cursor = start
        for part in parts.sorted(by: { $0.start < $1.start }) {
            if part.start > cursor, cursor < end { pieces.append(MediaRange(start: cursor, end: min(part.start, end))) }
            cursor = max(cursor, part.end)
        }
        if cursor < end { pieces.append(MediaRange(start: cursor, end: end)) }
        return pieces
    }
}
