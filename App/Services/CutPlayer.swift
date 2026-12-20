import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// Plays a cut exactly as it will be exported.
@MainActor @Observable
final class CutPlayer {
    /// The camera and a voiceover have their own sound settings. Changing them while one is recording could silence it.
    static var isMicrophoneInUse = false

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
    /// What is being played. Its look can change while it plays.
    private(set) var cut: RenderedCut?
    /// Goes up whenever the look changes, so outlines follow what they're drawn around.
    private(set) var looks = 0

    @ObservationIgnored private var ticking: Any?
    @ObservationIgnored private var status: NSKeyValueObservation?
    @ObservationIgnored private var ending: (any NSObjectProtocol)?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var isStale = false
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
        if isReady, problem == nil, show(plan) {
            // Only the look changed, so the same cut carries on.
            isLoading = false
            (self.loop, stopsAt) = (loop, stop)
            // Going to where it already is would throw away the new picture.
            if isSeeking || abs(player.currentTime().seconds - time) > 0.001 { seek(to: time) }
            if play { self.play() }
            return
        }
        isLoading = true
        loading = Task {
            do {
                let cut = try await CutRenderer.render(plan)
                guard !Task.isCancelled else { return }
                self.cut = cut
                looks += 1
                player.replaceCurrentItem(with: cut.playerItem())
                (problem, isReady, isLoading, isSeeking, target) = (nil, true, false, false, nil)
                seek(to: time)
                (self.loop, stopsAt) = (loop, stop)
                if wasPlaying { self.play() }
            } catch {
                guard !Task.isCancelled else { return }
                (problem, isReady, isLoading) = ("The original video can’t be opened.", false, false)
                player.replaceCurrentItem(with: nil)
                self.cut = nil
            }
        }
    }

    /// Shows a new look right away, for sliders and dragging. False when the cut has to be put together again.
    @discardableResult
    func show(_ plan: RenderPlan) -> Bool {
        guard let cut, cut.show(plan) else { return false }
        looks += 1
        // A paused player only draws again when it's given its instructions anew.
        if isSeeking { isStale = true } else { redraw() }
        return true
    }

    private func redraw() {
        isStale = false
        if player.rate == 0, let cut { player.currentItem?.videoComposition = cut.videoComposition.mutableCopy() as? AVVideoComposition }
    }

    /// Text, photos and clips on the picture right now.
    var onPicture: [OnPicture] {
        _ = looks
        return cut?.onPicture(at: MediaTime(rounding: time)) ?? []
    }

    /// Width divided by height.
    var ratio: Double? { cut.map { $0.size.width / $0.size.height } }

    func play() {
        guard isReady else { return }
        if !player.isMuted { prepareSound() }
        if time >= duration - 0.05 { seek(to: loop?.lowerBound ?? 0) }
        player.play()
        isPlaying = true
    }

    private func prepareSound() {
        let sound = AVAudioSession.sharedInstance()
        if !Self.isMicrophoneInUse {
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
                guard let self else { return }
                self.isSeeking = false
                self.chase()
                // The look changed on the way here.
                if !self.isSeeking, self.isStale { self.redraw() }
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
