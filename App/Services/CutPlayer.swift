import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// Plays a cut exactly as it will be exported.
@MainActor @Observable
final class CutPlayer {
    /// The camera has its own sound settings. Changing them while it's open could silence the next take.
    static var isCameraOpen = false

    let player = AVPlayer()
    private(set) var time = 0.0
    private(set) var duration = 0.0
    private(set) var isPlaying = false
    private(set) var isReady = false
    /// A new cut is on its way. The old one stays on screen until then.
    private(set) var isLoading = false
    /// Why there's nothing to play, in words for the creator.
    private(set) var problem: String?
    private(set) var loop: ClosedRange<Double>?

    @ObservationIgnored private var ticking: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var ending: (any NSObjectProtocol)?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var stopsAt: Double?

    init(isMuted: Bool = false) {
        player.isMuted = isMuted
        player.actionAtItemEnd = .pause
        ticking = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        }
        status = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let isPlaying = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = isPlaying }
        }
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.reachedEnd(of: item) }
        }
    }

    deinit {
        if let ticking { player.removeTimeObserver(ticking) }
        if let ending { NotificationCenter.default.removeObserver(ending) }
    }

    /// Swaps in a new cut. The old one stays on screen until the new one is ready.
    func load(_ plan: RenderPlan, at position: Double = 0, play: Bool = false, loop: ClosedRange<Double>? = nil, stop: Double? = nil) {
        loading?.cancel()
        let wasPlaying = play
        player.pause()
        duration = plan.duration.seconds
        time = min(max(position, 0), duration)
        isLoading = true
        loading = Task {
            do {
                let cut = try await CutRenderer.render(plan)
                guard !Task.isCancelled else { return }
                player.replaceCurrentItem(with: cut.playerItem())
                (problem, isReady, isLoading, isSeeking, target) = (nil, true, false, false, nil)
                seek(to: time)
                (self.loop, stopsAt) = (loop, stop)
                if wasPlaying { self.play() }
            } catch {
                guard !Task.isCancelled else { return }
                (problem, isReady, isLoading) = ("The original video can’t be opened.", false, false)
                player.replaceCurrentItem(with: nil)
            }
        }
    }

    func play() {
        guard isReady else { return }
        if !player.isMuted { prepareSound() }
        if time >= duration - 0.05 { seek(to: loop?.lowerBound ?? 0) }
        player.play()
        isPlaying = true
    }

    private func prepareSound() {
        let sound = AVAudioSession.sharedInstance()
        if !Self.isCameraOpen {
            try? sound.setCategory(.playback)
        } else if sound.currentRoute.outputs.contains(where: { $0.portType == .builtInReceiver }) {
            // While filming, iPhones play through the earpiece unless they're told not to.
            try? sound.overrideOutputAudioPort(.speaker)
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func toggle() { isPlaying ? pause() : play() }

    /// Always lands on the latest place asked for, so scrubbing never lags behind the finger.
    func seek(to seconds: Double) {
        time = min(max(seconds, 0), duration)
        target = time
        guard !isSeeking else { return }
        chase()
    }

    /// Moves there by hand, which ends any loop.
    func scrub(to seconds: Double) {
        loop = nil
        stopsAt = nil
        pause()
        seek(to: seconds)
    }

    /// Plays one stretch over and over, until the creator scrubs or stops it.
    func loop(_ range: ClosedRange<Double>) {
        loop = max(0, range.lowerBound)...min(duration, range.upperBound)
        stopsAt = nil
        seek(to: range.lowerBound)
        play()
    }

    /// Plays one stretch once.
    func play(_ range: ClosedRange<Double>) {
        loop = nil
        stopsAt = range.upperBound
        seek(to: range.lowerBound)
        play()
    }

    private func chase() {
        guard let next = target else { return }
        isSeeking = true
        target = nil
        player.seek(to: CMTime(seconds: next, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.isSeeking = false
                self?.chase()
            }
        }
    }

    /// The player stops by itself at the very end, so a loop that runs to the end has to be started again.
    private func reachedEnd(of item: AVPlayerItem?) {
        guard let item, item === player.currentItem, let loop, loop.upperBound >= duration - 0.05 else { return }
        seek(to: loop.lowerBound)
        player.play()
        isPlaying = true
    }

    private func tick(_ now: Double) {
        guard !isSeeking, target == nil, now.isFinite, isReady else { return }
        time = min(now, duration)
        if let loop, loop.upperBound < duration - 0.05, now >= loop.upperBound - 0.02, isPlaying { return seek(to: loop.lowerBound) }
        if let stopsAt, now >= stopsAt {
            self.stopsAt = nil
            pause()
        }
    }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    var fills = true

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
    }
}
