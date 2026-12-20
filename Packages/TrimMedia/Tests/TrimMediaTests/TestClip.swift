import AVFoundation
import CoreGraphics
import Foundation
import TrimCore

/// Makes small videos where every frame shows its own number, so a test can tell exactly which source frame it is
/// looking at. Nothing here is real footage.
enum TestClip {
    static let fps = 30
    static let bits = 10

    /// Everything the tests make. It goes when they're done, or a few hundred runs fill the disk.
    private static let root: URL = {
        atexit { try? FileManager.default.removeItem(at: TestClip.root) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("trim-tests-\(UUID().uuidString)", isDirectory: true)
    }()

    static var folder: URL {
        let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// `tones` are the stretches with sound. Nil makes a clip with no sound track at all. `room` is a steady hiss behind them.
    /// `missing` frames were never filmed, as when a phone is too busy to keep up.
    static func make(seconds: Double, size: CGSize = CGSize(width: 360, height: 640), tones: [ClosedRange<Double>]? = [],
                     isRotated: Bool = false, movement: ClosedRange<Double>? = nil, room: Double = 0,
                     missing: Range<Int>? = nil) async throws -> URL {
        let url = folder.appendingPathComponent("clip.mov")
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let stored = isRotated ? CGSize(width: size.height, height: size.width) : size
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: stored.width, AVVideoHeightKey: stored.height,
        ])
        // The same quarter turn an iPhone writes when it is held upright.
        if isRotated { video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.width, ty: 0) }
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: stored.width, kCVPixelBufferHeightKey as String: stored.height,
        ])
        writer.add(video)
        var audio: AVAssetWriterInput?
        if tones != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            writer.add(input)
            audio = input
        }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let pool = pixels.pixelBufferPool

        // Picture and sound are fed separately, because the writer holds one back until the other catches up.
        let frames = Int((seconds * Double(fps)).rounded())
        async let picture: Void = feed(video, count: frames) { index in
            if missing?.contains(index) == true { return true }
            let isMoving = movement?.contains(Double(index) / Double(fps)) ?? false
            guard writer.status == .writing,
                  let buffer = frame(index, stored, upright: size, isRotated: isRotated, isMoving: isMoving, pool: pool) else { return false }
            return pixels.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
        }
        if let audio, let tones {
            let (batch, total) = (4_410, Int(seconds * 44_100))
            await feed(audio, count: (total + batch - 1) / batch) { index in
                guard writer.status == .writing, let sound = sound(index * batch..<min((index + 1) * batch, total), tones: tones, room: room) else { return false }
                return audio.append(sound)
            }
        }
        await picture
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private static func feed(_ input: AVAssetWriterInput, count: Int, _ append: @escaping (Int) -> Bool) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var index = 0
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "trim.test.feed")) {
                while input.isReadyForMoreMediaData, index <= count {
                    if index < count, append(index) { index += 1; continue }
                    index = count + 1
                    input.markAsFinished()
                    done.resume()
                }
            }
        }
    }

    /// Bands from top to bottom, white for one and black for zero. A red square marks the top left.
    private static func frame(_ index: Int, _ stored: CGSize, upright: CGSize, isRotated: Bool, isMoving: Bool,
                              pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(stored.width), height: Int(stored.height),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.itur_709)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // Work in upright, top-left coordinates from here on.
        context.translateBy(x: 0, y: stored.height)
        context.scaleBy(x: 1, y: -1)
        if isRotated {
            // Undo the quarter turn, so the player's turn brings it back upright.
            context.concatenate(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: upright.width))
        }
        context.setFillColor(gray: 0.35, alpha: 1)
        context.fill(CGRect(origin: .zero, size: upright))
        let band = upright.height / CGFloat(bits + 2)
        for bit in 0..<bits {
            context.setFillColor(gray: index >> bit & 1 == 1 ? 1 : 0, alpha: 1)
            context.fill(CGRect(x: upright.width * 0.25, y: band * CGFloat(bit + 1), width: upright.width * 0.5, height: band))
        }
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: upright.width * 0.2, height: band))
        if isMoving {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: upright.width * 0.8, y: CGFloat(index % 12) / 12 * upright.height, width: upright.width * 0.2, height: upright.height / 3))
        }
        return buffer
    }

    private static func sound(_ range: Range<Int>, tones: [ClosedRange<Double>], room: Double) -> CMSampleBuffer? {
        let samples = range.map { index -> Int16 in
            let time = Double(index) / 44_100
            // The same hiss every time, so a test can't pass by luck.
            var noise = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
            noise = (noise ^ (noise >> 30)) &* 0xBF58_476D_1CE4_E5B9
            noise = (noise ^ (noise >> 27)) &* 0x94D0_49BB_1331_11EB
            let hiss = Double(noise >> 48) / 32_768 - 1
            return Int16(hiss * room + (tones.contains { $0.contains(time) } ? sin(time * 2 * .pi * 880) * 12_000 : 0))
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        let size = samples.count * 2
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let format else { return nil }
        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: samples.count,
            presentationTimeStamp: CMTime(value: CMTimeValue(range.lowerBound), timescale: 44_100), packetDescriptions: nil, sampleBufferOut: &buffer)
        return buffer
    }

    // MARK: Reading frames back

    /// The frame number shown in a picture.
    static func number(in image: CGImage) -> Int {
        let picture = Picture(image)
        return (0..<bits).reduce(0) { $0 | (picture.brightness(0.5, (CGFloat($1) + 1.5) / CGFloat(bits + 2)) > 128 ? 1 << $1 : 0) }
    }

    /// Reads colours at a position given as a share of the width and height, from the top left.
    struct Picture {
        let width: Int, height: Int
        let bytes: [UInt8]

        init(_ image: CGImage) {
            (width, height) = (image.width, image.height)
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.bytes = bytes
        }

        func colour(_ x: CGFloat, _ y: CGFloat) -> (red: Int, green: Int, blue: Int) {
            let index = (min(height - 1, Int(y * CGFloat(height))) * width + min(width - 1, Int(x * CGFloat(width)))) * 4
            return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
        }

        func brightness(_ x: CGFloat, _ y: CGFloat) -> Int {
            let c = colour(x, y)
            return (c.red + c.green + c.blue) / 3
        }

        func isRed(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let c = colour(x, y)
            return c.red > 150 && c.green < 110 && c.blue < 110
        }
    }
}
