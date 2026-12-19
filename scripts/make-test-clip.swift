// Draws a plain stand-in for the sample clip, so the app can be built and tested without any real footage.
// It's 24 seconds, upright and silent, like the sample. Each moment in the manifest gets its own colour.
//
//   swift scripts/make-test-clip.swift Fixtures/SweetCoffee/raw0.mp4
import AVFoundation
import CoreText
import Foundation

struct Manifest: Decodable {
    struct Moment: Decodable { let id: String, title: String, startMs: Int, endMs: Int }
    let moments: [Moment]
}

guard CommandLine.arguments.count == 2 else { fatalError("Say where to save the clip.") }
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = output.deletingLastPathComponent()
let moments = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json"))).moments
let (width, height, fps) = (720, 1280, 24)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// Far enough apart that a test can tell which moment a frame belongs to.
let colours: [(CGFloat, CGFloat, CGFloat)] = [(0.75, 0.35, 0.25), (0.45, 0.45, 0.48), (0.90, 0.60, 0.20), (0.25, 0.50, 0.85), (0.55, 0.30, 0.65),
                                              (0.85, 0.40, 0.60), (0.20, 0.62, 0.50), (0.60, 0.42, 0.22), (0.30, 0.30, 0.34), (0.55, 0.70, 0.25)]

func context(_ data: UnsafeMutableRawPointer? = nil, _ row: Int = 0) -> CGContext {
    CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}

func scene(_ moment: Manifest.Moment, _ colour: (CGFloat, CGFloat, CGFloat)) -> CGImage {
    let canvas = context()
    canvas.setFillColor(red: colour.0, green: colour.1, blue: colour.2, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
    // Someone facing the camera, about where a person would be.
    canvas.setFillColor(gray: 1, alpha: 0.28)
    canvas.fillEllipse(in: CGRect(x: 235, y: 700, width: 250, height: 290))
    canvas.fillEllipse(in: CGRect(x: 110, y: -120, width: 500, height: 780))
    let text = CFAttributedStringCreate(nil, moment.title as CFString, [
        kCTFontAttributeName: CTFontCreateWithName("Helvetica-Bold" as CFString, 46, nil), kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 0.9),
    ] as CFDictionary)!
    let line = CTLineCreateWithAttributedString(text)
    canvas.textPosition = CGPoint(x: (CGFloat(width) - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: 560)
    CTLineDraw(line, canvas)
    return canvas.makeImage()!
}

let scenes = zip(moments, colours).map { ($0, scene($0, $1)) }
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(url: output, fileType: .mp4)
let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
])
writer.add(video)
guard writer.startWriting() else { fatalError("\(String(describing: writer.error))") }
writer.startSession(atSourceTime: .zero)

for index in 0..<(moments.last!.endMs * fps / 1000) {
    let time = Double(index) / Double(fps)
    let (moment, image) = scenes.first { time * 1000 < Double($0.0.endMs) }!
    while !video.isReadyForMoreMediaData { usleep(2000) }
    var made: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pixels.pixelBufferPool!, &made)
    guard let buffer = made else { fatalError("Out of memory") }
    CVPixelBufferLockBaseAddress(buffer, [])
    let canvas = context(CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetBytesPerRow(buffer))
    canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    // A bar that fills up over the moment, so it's clear when the picture moves.
    let share = (time - Double(moment.startMs) / 1000) / (Double(moment.endMs - moment.startMs) / 1000)
    canvas.setFillColor(gray: 1, alpha: 0.9)
    canvas.fill(CGRect(x: 160, y: 510, width: 400 * share, height: 12))
    CVPixelBufferUnlockBaseAddress(buffer, [])
    guard pixels.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))) else { fatalError("\(String(describing: writer.error))") }
}
video.markAsFinished()
writer.endSession(atSourceTime: CMTime(value: CMTimeValue(moments.last!.endMs), timescale: 1000))
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
guard writer.status == .completed else { fatalError("\(String(describing: writer.error))") }
print("Made a stand-in clip at \(output.lastPathComponent)")
