import CoreMedia
import TrimCore

extension CMTime {
    /// Exact whenever Core Media can hold the fraction, which covers every normal frame and sample rate.
    public init(_ time: MediaTime) {
        if let scale = CMTimeScale(exactly: time.timescale) {
            self.init(value: time.value, timescale: scale)
        } else {
            self.init(seconds: time.seconds, preferredTimescale: 705_600_000)
        }
    }
}

extension CMTimeRange {
    public init(_ range: MediaRange) {
        self.init(start: CMTime(range.start), end: CMTime(range.end))
    }
}

extension MediaTime {
    /// Nil for the special values Core Media uses, such as an indefinite duration.
    public init?(_ time: CMTime) {
        guard time.isNumeric, time.timescale > 0 else { return nil }
        self.init(value: time.value, timescale: Int64(time.timescale))
    }

    /// For times that start out as decimals, such as a recogniser's.
    public init(rounding seconds: Double) {
        self = .milliseconds(Int64((seconds * 1000).rounded()))
    }
}
