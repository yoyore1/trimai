import CoreMedia
import Testing
import TrimCore
@testable import TrimMedia

@Test func timesConvertExactly() {
    #expect(CMTime(MediaTime.milliseconds(41)) == CMTime(value: 41, timescale: 1000))
    #expect(CMTime(MediaTime(value: 1001, timescale: 30000)) == CMTime(value: 1001, timescale: 30000))
    let range = CMTimeRange(MediaRange(start: .seconds(8), end: .seconds(11)))
    #expect(range.duration == CMTime(value: 3, timescale: 1))
}
