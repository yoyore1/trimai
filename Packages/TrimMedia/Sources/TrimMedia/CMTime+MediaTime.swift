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
