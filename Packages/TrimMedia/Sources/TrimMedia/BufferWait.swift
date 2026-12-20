import AVFoundation

/// Waits for a reader's next piece on a thread of its own.
///
/// `copyNextSampleBuffer` holds its thread until the piece is there. Async code shares only a few threads, and the reader can need one of them
/// to get the piece ready. With enough readers going at once, every thread waits and nothing is left to do the work.
final class BufferWait: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "TrimMedia.BufferWait", qos: .userInitiated, attributes: .concurrent)
    private let output: AVAssetReaderOutput

    init(_ output: AVAssetReaderOutput) { self.output = output }

    private struct Piece: @unchecked Sendable { let buffer: CMSampleBuffer? }

    /// Nil at the end. One at a time, like the reader itself.
    func next() async -> CMSampleBuffer? {
        await withCheckedContinuation { (done: CheckedContinuation<Piece, Never>) in
            Self.queue.async { done.resume(returning: Piece(buffer: self.output.copyNextSampleBuffer())) }
        }.buffer
    }
}
