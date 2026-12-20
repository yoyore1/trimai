import AVFoundation
import CoreImage

/// Paints frames that need more than one picture at once, which is only when a clip plays on top of the video. Everything else goes through
/// Apple's own one-picture path, and both end in the same painter.
final class LayerCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    final class Instruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
        let timeRange: CMTimeRange
        let enablePostProcessing = false
        let containsTweening = true
        let requiredSourceTrackIDs: [NSValue]?
        let passthroughTrackID = kCMPersistentTrackID_Invalid
        let painter: FramePainter
        let main: CMPersistentTrackID

        init(painter: FramePainter, main: CMPersistentTrackID, layers: [CMPersistentTrackID], range: CMTimeRange) {
            (self.painter, self.main, timeRange) = (painter, main, range)
            requiredSourceTrackIDs = ([main] + layers).map { NSNumber(value: $0) }
        }
    }

    private static let format: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.format }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.format }

    private let queue = DispatchQueue(label: "trim.compositor", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var cancelled = false

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        lock.withLock { cancelled = false }
        queue.async { [self] in
            if lock.withLock({ cancelled }) { return request.finishCancelledRequest() }
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? Instruction, let frame = request.sourceFrame(byTrackID: instruction.main),
                      let target = request.renderContext.newPixelBuffer() else { return request.finish(with: RenderError.nothingToRender) }
                let painted = instruction.painter.paint(CIImage(cvPixelBuffer: frame), at: request.compositionTime) { track in
                    request.sourceFrame(byTrackID: track).map { CIImage(cvPixelBuffer: $0) }
                }
                // The target says itself how its colours are stored. Naming a colour space here instead makes the picture lighter.
                guard let task = try? context.startTask(toRender: painted, to: CIRenderDestination(pixelBuffer: target)) else {
                    return request.finish(with: RenderError.nothingToRender)
                }
                _ = try? task.waitUntilCompleted()
                request.finish(withComposedVideoFrame: target)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.withLock { cancelled = true }
        queue.async { [self] in lock.withLock { cancelled = false } }
    }
}
