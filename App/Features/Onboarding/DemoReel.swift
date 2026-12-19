import SwiftUI
import TrimCore
import TrimMedia

/// The practice clip as the first run uses it. One clip and its manifest feed every scene, and the real edit engine
/// makes every cut shown, so swapping in new footage changes them all.
@MainActor @Observable
final class DemoReel {
    /// Named after what's in the picture. Each raw value is a moment in the manifest.
    enum Shot: String {
        case talk = "miss", think = "pause", glass = "A", code = "code", laugh = "restart", bag = "brand", pour = "pour", cheers = "ending"
    }

    let clip: URL?
    let firstCut: ProjectDocument?
    /// What the creator has tried in each demonstration. It never touches their library.
    private var practices: [EditingPain: ProjectDocument] = [:]

    init() {
        clip = Sample.clip
        firstCut = Sample.clip == nil ? nil : Sample.project()
        for pain in EditingPain.allCases {
            guard var project = firstCut else { break }
            // Scout's example begins with the opening that was filmed without the discount line.
            if pain == .brief, let group = project.material.opening, let other = group.takes.last {
                try? project.apply([.chooseTake(group: group.id, take: other)], summary: "Example")
            }
            practices[pain] = project
        }
    }

    var isAvailable: Bool { firstCut != nil }
    var length: MediaTime { firstCut?.material.assets.first?.duration ?? .zero }
    var hasSound: Bool { firstCut?.material.assets.first?.hasAudio ?? false }

    func practice(_ pain: EditingPain) -> ProjectDocument? { practices[pain] }

    func change(_ pain: EditingPain, _ operations: [EditOperation]) {
        guard var project = practices[pain], (try? project.apply(operations, summary: "Tried an edit")) != nil else { return }
        practices[pain] = project
    }

    func plan(for project: ProjectDocument) -> RenderPlan { RenderPlan(project: project, originals: original) }
    func original(_ asset: SourceAsset) -> URL { clip ?? URL.temporaryDirectory }

    func range(of shot: Shot) -> MediaRange? { firstCut?.material.segment(SegmentID(shot.rawValue))?.range }

    /// The frame that shows a moment best.
    func time(of id: SegmentID) -> MediaTime {
        guard let segment = firstCut?.material.segment(id) else { return .zero }
        return segment.range.start + MediaTime(rounding: segment.range.duration.seconds * (segment.kind == .action ? 0.58 : 0.35))
    }

    /// Every moment that could be in this cut, in order. The ones that aren't leave a gap worth showing.
    func slots(in project: ProjectDocument) -> [SourceSegment] {
        project.state.order.compactMap { slot in
            switch slot {
            case .segment(let id): project.material.segment(id)
            case .takes(let group): project.state.chosenTakes[group].flatMap(project.material.segment)
            }
        }
    }

    /// The few words being said at one instant of the original, the way a caption would show them.
    func words(at time: MediaTime) -> String? {
        guard let words = firstCut?.material.segments.first(where: { $0.range.contains(time) })?.words else { return nil }
        var lines: [[Word]] = [[]]
        for word in words {
            lines[lines.count - 1].append(word)
            let isFull = words.count > 4 && lines[lines.count - 1].count == 3
            if isFull || word.text.hasSuffix("…") { lines.append([]) }
        }
        let said = lines.last { line in line.first.map { $0.range.start <= time } ?? false }
        return said?.map(\.text).joined(separator: " ")
    }

    /// Why a moment stayed, in Pip's words.
    func reasonKept(_ segment: SourceSegment) -> String {
        if segment.kind == .action { return "Quiet \(segment.title.lowercased().replacingOccurrences(of: "the ", with: "")) kept" }
        let proof = firstCut?.briefResults.first { result in
            if case .found(let evidence?) = result.status { evidence.segmentID == segment.id } else { false }
        }
        guard let proof else { return "Clean take kept" }
        return proof.requirement.rule.words.contains(where: \.isNumber) ? "Promo code kept" : "Product name kept"
    }
}

/// One frame of the practice clip.
struct ShotImage: View {
    let reel: DemoReel
    let shot: DemoReel.Shot
    var height: CGFloat = 220

    var body: some View { FrameImage(url: reel.clip, time: reel.time(of: SegmentID(shot.rawValue)), height: height, anchor: UnitPoint(x: 0.5, y: 0.42)) }
}

// MARK: Pieces the story screens share

/// Full-bleed footage with a frame behind it, so there's always something to see.
struct StoryBackdrop: View {
    let reel: DemoReel
    let player: CutPlayer
    let poster: DemoReel.Shot
    let shade: [Gradient.Stop]

    var body: some View {
        ZStack {
            Color(hex: 0x181311)
            ShotImage(reel: reel, shot: poster, height: 852)
            if player.isReady { PlayerSurface(player: player.player) }
            LinearGradient(stops: shade, startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }
}

struct GlassButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Color(hex: 0x13100F).opacity(0.5), in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.14)) }
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.press).accessibilityLabel(label)
    }
}

/// Three little rays, from the brand's doodles.
struct Rays: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            for (from, to) in [((5.0, 21.0), (10.0, 4.0)), ((15, 29), (36, 9)), ((23, 39), (44, 32))] {
                path.move(to: CGPoint(x: rect.minX + from.0 / 50 * rect.width, y: rect.minY + from.1 / 49 * rect.height))
                path.addLine(to: CGPoint(x: rect.minX + to.0 / 50 * rect.width, y: rect.minY + to.1 / 49 * rect.height))
            }
        }
    }
}

struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        return Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            for point in [CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.midX, y: rect.maxY),
                          CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.midX, y: rect.minY)] {
                path.addQuadCurve(to: point, control: centre)
            }
        }
    }
}
