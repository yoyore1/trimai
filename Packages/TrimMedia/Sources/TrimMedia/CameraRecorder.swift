#if os(iOS)
import AVFoundation
import TrimCore

public enum CameraError: Error, Equatable, Sendable {
    case cameraDenied, microphoneDenied, noCamera, noSpace, failed(String)
}

/// The camera and its recording. Every method can be called from anywhere; the work happens on one private queue.
public final class CameraRecorder: NSObject, @unchecked Sendable {
    public enum Event: Sendable {
        /// A call, another app or the lock screen took the camera. What was filmed so far is in the file.
        case interrupted(URL?)
        case resumed
        case stoppedForSpace(URL?)
    }

    public let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "trim.camera", qos: .userInitiated)
    private let video = AVCaptureVideoDataOutput()
    private let audio = AVCaptureAudioDataOutput()
    private let onEvent: @Sendable (Event) -> Void
    private var camera: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var take: TakeWriter?
    private var listener: LiveListener?
    private var isMirrored = false
    private var observers: [NSObjectProtocol] = []

    public init(onEvent: @escaping @Sendable (Event) -> Void) {
        self.onEvent = onEvent
        super.init()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    /// Asks for the camera and then the microphone, only when the creator opens the camera.
    public static func requestPermission() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.cameraDenied }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CameraError.microphoneDenied }
    }

    public static var hasCamera: Bool { AVCaptureDevice.default(for: .video) != nil }

    public func open(_ position: AVCaptureDevice.Position, mirrored: Bool) async throws {
        try await onQueue { [self] in
            if observers.isEmpty { watchInterruptions() }
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            try use(position, mirrored: mirrored)
            if session.outputs.isEmpty {
                guard let microphone = AVCaptureDevice.default(for: .audio),
                      case let input = try AVCaptureDeviceInput(device: microphone), session.canAddInput(input),
                      session.canAddOutput(video) else { throw CameraError.failed("The microphone isn’t available") }
                session.addInput(input)
                video.alwaysDiscardsLateVideoFrames = false
                video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
                video.setSampleBufferDelegate(self, queue: queue)
                audio.setSampleBufferDelegate(self, queue: queue)
                session.addOutput(video)
                guard session.canAddOutput(audio) else { throw CameraError.failed("The microphone isn’t available") }
                session.addOutput(audio)
            }
            aim()
        }
        queue.async { [self] in if !session.isRunning { session.startRunning() } }
    }

    public func close() {
        queue.async { [self] in
            listener = nil
            if session.isRunning { session.stopRunning() }
        }
    }

    /// Copies of the sound go to the prompter while this is set.
    public func listen(with listener: LiveListener?) { queue.async { [self] in self.listener = listener } }

    public func startRecording(to url: URL) async throws {
        try await onQueue { [self] in
            guard session.isRunning, take == nil else { throw CameraError.failed("The camera isn’t ready") }
            guard Self.freeSpace(at: url) > 500_000_000 else { throw CameraError.noSpace }
            aim()
            take = try TakeWriter(url: url, audio: audio.recommendedAudioSettingsForAssetWriter(writingTo: .mov))
        }
    }

    /// The finished file, or nil when nothing was filmed.
    public func stopRecording() async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in finishTake { continuation.resume(returning: $0) } }
        }
    }

    // MARK: On the camera queue

    private func onQueue(_ work: @escaping () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func use(_ position: AVCaptureDevice.Position, mirrored: Bool) throws {
        isMirrored = mirrored && position == .front
        guard camera?.device.position != position else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else { throw CameraError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        if let camera { session.removeInput(camera) }
        guard session.canAddInput(input) else { throw CameraError.failed("This camera isn’t available") }
        session.addInput(input)
        camera = input
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
    }

    /// Turns the picture the way the phone is held. Never during a take.
    private func aim() {
        guard take == nil, let connection = video.connection(with: .video) else { return }
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = isMirrored
        }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .auto }
    }

    private func finishTake(_ done: @escaping (URL?) -> Void) {
        guard let take else { return done(nil) }
        self.take = nil
        take.finish(done)
    }

    private func watchInterruptions() {
        func watch(_ name: Notification.Name, _ action: @escaping () -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                self?.queue.async(execute: action)
            })
        }
        watch(AVCaptureSession.wasInterruptedNotification) { [weak self] in self?.finishTake { self?.onEvent(.interrupted($0)) } }
        watch(AVCaptureSession.interruptionEndedNotification) { [weak self] in self?.onEvent(.resumed) }
        watch(AVCaptureSession.runtimeErrorNotification) { [weak self] in
            self?.finishTake { self?.onEvent(.interrupted($0)) }
            self?.session.startRunning()
        }
    }

    static func freeSpace(at url: URL) -> Int64 {
        let values = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }
}

extension CameraRecorder: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audio {
            // The recording always comes first. The prompter only gets what is left over.
            take?.append(audio: sampleBuffer)
            listener?.append(sampleBuffer)
        } else {
            take?.append(video: sampleBuffer)
            if take?.needsSpaceCheck == true, let url = take?.url, Self.freeSpace(at: url) < 200_000_000 {
                finishTake { [onEvent] in onEvent(.stoppedForSpace($0)) }
            }
        }
    }
}

/// Writes one take. The file is readable every two seconds, so a crash or a flat battery loses almost nothing.
private final class TakeWriter {
    let url: URL
    private let writer: AVAssetWriter
    private let sound: AVAssetWriterInput
    private var picture: AVAssetWriterInput?
    private var frames = 0

    /// About every ten seconds.
    var needsSpaceCheck: Bool { frames > 0 && frames % 300 == 0 }

    init(url: URL, audio settings: [String: Any]?) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(url: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        sound = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        sound.expectsMediaDataInRealTime = true
        if writer.canAdd(sound) { writer.add(sound) }
    }

    func append(video buffer: CMSampleBuffer) {
        if picture == nil { start(with: buffer) }
        guard writer.status == .writing, let picture, picture.isReadyForMoreMediaData else { return }
        picture.append(buffer)
        frames += 1
    }

    func append(audio buffer: CMSampleBuffer) {
        // Sound from before the first picture would push the two out of step.
        guard writer.status == .writing, picture != nil, sound.isReadyForMoreMediaData else { return }
        sound.append(buffer)
    }

    private func start(with buffer: CMSampleBuffer) {
        guard let format = CMSampleBufferGetFormatDescription(buffer) else { return }
        let size = CMVideoFormatDescriptionGetDimensions(format)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
        ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { return }
        writer.add(input)
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
        picture = input
    }

    func finish(_ done: @escaping (URL?) -> Void) {
        guard writer.status == .writing, frames > 0 else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            return done(nil)
        }
        picture?.markAsFinished()
        sound.markAsFinished()
        let (writer, url) = (writer, url)
        // A take that couldn't be closed properly still has everything up to its last two seconds.
        writer.finishWriting { done(FileManager.default.fileExists(atPath: url.path) ? url : nil) }
    }
}
#endif
