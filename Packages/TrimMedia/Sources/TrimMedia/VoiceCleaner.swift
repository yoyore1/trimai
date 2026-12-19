import Accelerate
import AVFoundation
import TrimCore

/// Makes a copy of a clip's sound with less background noise and an even volume. The recording itself never changes, and the copy lines up
/// with it exactly, so the same cuts work on both. It runs on the phone.
public enum VoiceCleaner {
    /// Goes up when the sound changes, so old copies aren't used again.
    private static let version = 1
    private static let desk = Desk()

    /// The new sound, made the first time it's asked for. Nil when the clip has no sound. iOS may clear the folder, and then it's made again.
    /// `boost` is a percentage. Turning a voice up happens here, because here the peaks can be held back so nothing crackles.
    public static func file(for url: URL, isClean: Bool = true, boost: Int = 100,
                            in folder: URL = URL.cachesDirectory.appending(path: "CleanSound")) async throws -> URL? {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        let name = "\(url.deletingPathExtension().lastPathComponent)-\(size)-v\(version)"
        let home = folder.appending(path: "\(name)\(isClean ? "" : "-asfilmed")\(boost == 100 ? "" : "-\(boost)").caf")
        if FileManager.default.fileExists(atPath: home.path) { return home }
        let made = try await desk.make(home) { try await make(url, home, isClean: isClean, boost: Float(boost) / 100) }
        if boost != 100 { forget(name, in: folder, except: home) }
        return made
    }

    /// Trying out volumes shouldn't fill the phone. One that's needed again is made again.
    private static func forget(_ name: String, in folder: URL, except home: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.lastPathComponent.hasPrefix(name + "-") && file.lastPathComponent != home.lastPathComponent {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if date.timeIntervalSinceNow < -600 { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// The player and the export can ask for the same clip at once. It's only made once.
    private actor Desk {
        private var running: [URL: Task<URL?, Error>] = [:]

        func make(_ home: URL, _ work: @escaping @Sendable () async throws -> URL?) async throws -> URL? {
            if let task = running[home] { return try await task.value }
            let task = Task.detached(priority: .userInitiated) { try await work() }
            running[home] = task
            defer { running[home] = nil }
            return try await task.value
        }
    }

    // MARK: Making it

    static let rate = 48_000.0
    private static let size = 2048
    private static let hop = 512
    private static let perHop = Double(hop) / rate

    /// How loud talking should be, and how far from that anything may be moved.
    private static let target: Float = -20
    private static let mostLift: Float = 18
    private static let mostDrop: Float = -10
    private static let ceiling: Float = 0.84
    /// Noise is turned down, not taken out. Taking it all out makes a voice sound like it's under water.
    private static let quietest: Float = 0.25

    private static func make(_ url: URL, _ home: URL, isClean: Bool, boost: Float) async throws -> URL? {
        let study = Study()
        let first = Frames()
        guard try await SoundReader.read(url, rate: rate, { samples, at in first.add(samples, at: at) { study.look(at: $0) } }) else { return nil }
        first.finish { study.look(at: $0) }
        guard study.levels.contains(where: { $0 > -90 }) else { return nil }
        let gains = isClean ? study.gains() : study.levels.map { _ in 1 }

        try FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = home.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: partial) }
        let output = try Output(partial)
        let cleaner = Cleaner(noise: study.noise(), isOn: isClean)
        var index = 0
        let second = Frames()
        func handle(_ frame: [Float]) throws {
            try output.add(cleaner.clean(frame), gain: boost * gains[min(index, gains.count - 1)],
                           next: boost * gains[min(index + 1, gains.count - 1)])
            index += 1
        }
        _ = try await SoundReader.read(url, rate: rate) { samples, at in try second.add(samples, at: at) { try handle($0) } }
        // Nothing is written past the end of the recording.
        output.total = second.length
        try second.finish { try handle($0) }
        try output.close()
        try? FileManager.default.removeItem(at: home)
        try FileManager.default.moveItem(at: partial, to: home)
        return home
    }

    /// Hands out overlapping windows of sound, with silence where the recording has gaps. Window number n is centred on sample n × hop.
    private final class Frames {
        private var waiting = [Float](repeating: 0, count: size / 2)
        private(set) var length = 0

        func add(_ samples: UnsafeBufferPointer<Float>, at start: Int, _ use: ([Float]) throws -> Void) rethrows {
            if start > length {
                waiting.append(contentsOf: repeatElement(0, count: start - length))
                length = start
            }
            let skipped = min(max(length - start, 0), samples.count)
            waiting.append(contentsOf: samples[skipped...])
            length += samples.count - skipped
            try hand(out: use)
        }

        func finish(_ use: ([Float]) throws -> Void) rethrows {
            waiting.append(contentsOf: repeatElement(0, count: size))
            try hand(out: use)
        }

        private func hand(out use: ([Float]) throws -> Void) rethrows {
            var from = 0
            while waiting.count - from >= size {
                try use(Array(waiting[from..<from + size]))
                from += hop
            }
            waiting.removeFirst(from)
        }
    }

    private static let window: [Float] = (0..<size).map { Float(sin(Double.pi * (Double($0) + 0.5) / Double(size))) }

    /// A Fourier transform and its way back.
    private final class Spectrum {
        private let forward = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)!
        var real = [Float](repeating: 0, count: size / 2)
        var imaginary = [Float](repeating: 0, count: size / 2)

        func read(_ frame: [Float]) {
            let shaped = vDSP.multiply(frame, window)
            split { parts in
                shaped.withUnsafeBytes { vDSP.convert(interleavedComplexVector: Array($0.bindMemory(to: DSPComplex.self)), toSplitComplexVector: &parts) }
                forward.forward(input: parts, output: &parts)
            }
        }

        /// The strength of each pitch. The first one packs the lowest and the highest together, and neither matters for a voice.
        var power: [Float] { vDSP.add(vDSP.square(real), vDSP.square(imaginary)) }

        func write() -> [Float] {
            var frame = [Float](repeating: 0, count: size)
            split { parts in
                forward.inverse(input: parts, output: &parts)
                frame.withUnsafeMutableBytes { vDSP_ztoc(&parts, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(size / 2)) }
            }
            // Four windows overlap everywhere and add up to two. The transform there and back scales by twice its size.
            return vDSP.multiply(1 / Float(size * 2) / 2, vDSP.multiply(frame, window))
        }

        private func split(_ body: (inout DSPSplitComplex) -> Void) {
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var parts = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    body(&parts)
                }
            }
        }
    }

    private static func pitch(_ bin: Int) -> Double { Double(bin) * rate / Double(size) }
    /// Rumble, wind and knocks on the table sit below any voice.
    private static let rumble: [Float] = (0..<size / 2).map { Float(min(max((pitch($0) - 45) / 45, 0), 1)) }

    /// The first time through: how loud every moment is, and what the room sounds like when nobody talks.
    private final class Study {
        private(set) var levels: [Float] = []
        private let spectrum = Spectrum()
        /// Sounds sorted by how loud they were, so the quietest can be found without keeping everything.
        private var sums = [[Float]](repeating: [], count: 121)
        private var counts = [Int](repeating: 0, count: 121)

        func look(at frame: [Float]) {
            spectrum.read(frame)
            var power = vDSP.multiply(spectrum.power, rumble)
            power[0] = 0
            // Back to an ordinary loudness: full scale is zero.
            let energy = vDSP.sum(power) / Float(size * size)
            let level = max(-120, 10 * log10(energy + 1e-12))
            levels.append(level)
            let drawer = Int(-level)
            sums[drawer] = sums[drawer].isEmpty ? spectrum.power : vDSP.add(sums[drawer], spectrum.power)
            counts[drawer] += 1
        }

        private lazy var sorted = levels.filter { $0 > -90 }.sorted()
        private func level(_ share: Double) -> Float { sorted.isEmpty ? -120 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] }
        private var loud: Float { level(0.93) }
        private var room: Float { level(0.08) }

        /// The average of the quietest moments. Nil when they're not clearly quieter than the talking, because then they may be talking too.
        func noise() -> [Float]? {
            guard loud - room > 14 else { return nil }
            var (sum, count) = ([Float](repeating: 0, count: size / 2), 0)
            for drawer in stride(from: 90, through: 0, by: -1) where counts[drawer] > 0 {
                guard Float(-drawer) < room + 3 else { break }
                sum = vDSP.add(sum, sums[drawer])
                count += counts[drawer]
            }
            return count > 4 ? vDSP.multiply(1 / Float(count), sum) : nil
        }

        /// How much louder each moment should be. It follows the voice slowly and holds still between words, so the room never swells up.
        func gains() -> [Float] {
            let talking = max(room + 9, loud - 22)
            let reach = Int(0.9 / perHop)
            let isTalking = levels.map { $0 > talking }
            guard isTalking.filter({ $0 }).count > 8 else { return levels.map { _ in 1 } }
            func average(_ range: Range<Int>) -> Float? {
                let energy = range.lazy.filter { isTalking[$0] }.map { pow(10, self.levels[$0] / 10) }
                let (sum, count) = energy.reduce((Float(0), 0)) { ($0.0 + $1, $0.1 + 1) }
                return count > 6 ? 10 * log10(sum / Float(count)) : nil
            }
            let whole = average(levels.indices)!
            let lift = min(max(target - whole, mostDrop), mostLift)
            // Every tenth of a second is plenty for something this slow.
            let step = 10
            var points = stride(from: 0, to: levels.count, by: step).map { index in average(max(0, index - reach)..<min(levels.count, index + reach)) }
            var last = points.compactMap { $0 }.first ?? whole
            for index in points.indices { last = points[index] ?? last; points[index] = last }
            let decibels = points.map { lift + min(max((whole - $0!) * 0.7, -7), 7) }
            let smooth = decibels.indices.map { index in
                let near = decibels[max(0, index - 4)...min(decibels.count - 1, index + 4)]
                return near.reduce(0, +) / Float(near.count)
            }
            return levels.indices.map { index in
                let (low, share) = (index / step, Float(index % step) / Float(step))
                let next = smooth[min(low + 1, smooth.count - 1)]
                return pow(10, (smooth[low] + (next - smooth[low]) * share) / 20)
            }
        }
    }

    /// The second time through: turns down whatever sounds like the room.
    private final class Cleaner {
        private let noise: [Float]?
        private let spectrum = Spectrum()
        private var held = [Float](repeating: quietest, count: size / 2)

        private let isOn: Bool

        init(noise: [Float]?, isOn: Bool) { (self.noise, self.isOn) = (noise.map { vDSP.add(1e-9, $0) }, isOn) }

        func clean(_ frame: [Float]) -> [Float] {
            spectrum.read(frame)
            guard isOn else { return spectrum.write() }
            var gains = rumble
            if let noise {
                let power = spectrum.power
                for bin in 1..<size / 2 - 1 {
                    // Neighbours are looked at together, or single pitches would pop in and out like little bells.
                    let heard = (power[bin - 1] + 2 * power[bin] + power[bin + 1]) / 4
                    let clear = max(0, 1 - 1.8 * noise[bin] / max(heard, 1e-9))
                    let wanted = max(quietest, sqrt(clear))
                    // Opens at once for a voice, and closes slowly after it.
                    held[bin] = max(wanted, held[bin] * 0.82 + wanted * 0.18)
                    gains[bin] *= held[bin]
                }
            }
            gains[0] = 0
            vDSP.multiply(spectrum.real, gains, result: &spectrum.real)
            vDSP.multiply(spectrum.imaginary, gains, result: &spectrum.imaginary)
            return spectrum.write()
        }
    }

    /// Adds the windows back together, turns them up, and keeps every peak below the point where it would crackle.
    private final class Output {
        private let file: AVAudioFile
        private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        private var adding = [Float](repeating: 0, count: size)
        private var ready: [Float] = []
        private var last: (sound: [Float], limit: Float)?
        private var edge: Float = 1
        /// The first window reaches half its size before the start.
        private var early = size / 2
        private var written = 0
        var total = Int.max

        init(_ url: URL) throws {
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        }

        func add(_ window: [Float], gain: Float, next: Float) throws {
            vDSP.add(adding, window, result: &adding)
            var sound = Array(adding[..<hop])
            adding.removeFirst(hop)
            adding.append(contentsOf: repeatElement(0, count: hop))
            vDSP.multiply(sound, Self.line(gain, next), result: &sound)
            try limit(sound)
        }

        private static func line(_ from: Float, _ to: Float) -> [Float] { (0..<hop).map { from + (to - from) * Float($0) / Float(hop) } }

        /// Waits for the next stretch before letting one go, so the volume is already down when a peak arrives.
        private func limit(_ sound: [Float]) throws {
            let peak = vDSP.maximumMagnitude(sound)
            let allowed = peak > ceiling ? ceiling / peak : 1
            if let last {
                let next = min(last.limit, allowed, edge * 1.05)
                try write(vDSP.multiply(last.sound, Self.line(min(edge, last.limit), next)))
                edge = next
            }
            last = (sound, allowed)
        }

        private func write(_ sound: [Float]) throws {
            let skipped = min(early, sound.count)
            early -= skipped
            ready.append(contentsOf: sound[skipped...])
            if ready.count >= 32_768 { try flush() }
        }

        private func flush() throws {
            let count = min(ready.count, total - written)
            defer { ready.removeAll(keepingCapacity: true) }
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let channel = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            ready.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: count) }
            try file.write(from: buffer)
            written += count
        }

        func close() throws {
            try limit([Float](repeating: 0, count: hop))
            try flush()
        }
    }
}
