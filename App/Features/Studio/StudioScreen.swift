import SwiftUI
import TrimCore

struct StudioScreen: View {
    @Environment(AppModel.self) private var app
    @State private var height: CGFloat = 852

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                Hero(height: size.hero)
                if app.isLoaded {
                    if let next = app.upNext {
                        WeekCard()
                        SectionTitle(title: next.isFinished ? "Keep creating" : "Up next") {
                            if case .project(let project) = next { ProjectOptions(project: project) }
                        }
                        UpNextCard(next: next, height: size.card)
                        recents(without: next.id)
                    } else {
                        EmptyStudio()
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 121)
        }
        .scrollIndicators(.hidden)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { height = $0 }
    }

    /// The design gives smaller phones a shorter hero and card, so the titles stay clear of the dock.
    private var size: (hero: CGFloat, card: CGFloat) {
        switch height {
        case ...700: (98, 171)
        case ...760: (104, 185)
        case ...815: (115, 200)
        default: (131, 224)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Studio").trimType(.screen).foregroundStyle(Palette.text).titleSizeLimit().accessibilityAddTraits(.isHeader)
            Spacer()
            CircleButton(symbol: "magnifyingglass", label: "Search projects") { app.path.append(.projects) }
            CircleButton(symbol: "bell", label: app.queue.jobs.isEmpty ? "Activity" : "Activity, \(TimeText.count(app.queue.jobs.count, "video")) in progress") {
                app.sheet = .activity
            }
            .overlay(alignment: .topTrailing) {
                if !app.queue.jobs.isEmpty {
                    Circle().fill(Palette.apricot).frame(width: 8, height: 8).padding(2).background(Palette.card, in: .circle)
                        .offset(x: -5, y: 5).allowsHitTesting(false)
                }
            }
        }
        .frame(minHeight: 64)
    }

    @ViewBuilder private func recents(without id: ProjectID) -> some View {
        let recents = app.projects.filter { $0.id != id }.prefix(3)
        if !recents.isEmpty {
            SectionTitle(title: "Recent projects") {
                Button("See all") { app.path.append(.projects) }.buttonStyle(.textLink)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 12) {
                ForEach(Array(recents), id: \.id) { ProjectCover(project: $0) }
            }
        }
    }
}

// MARK: Hero

private struct Hero: View {
    let height: CGFloat
    @Environment(AppModel.self) private var app

    var body: some View {
        let name = app.preferences.name.split(separator: " ").first.map(String.init) ?? ""
        Button { app.sheet = .create } label: {
            VStack(alignment: .leading, spacing: 11) {
                Text(name.isEmpty ? "Ready to film?" : "Hey, \(name)!").trimType(.sheet, size: 26)
                Label("New video", systemImage: "plus").trimType(.smallBold).foregroundStyle(.white).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).frame(minHeight: 36).background(Palette.ink, in: .capsule)
            }
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: height - 38, alignment: .leading)
            .padding(19).padding(.trailing, 112)
            .background { HeroArt().accessibilityHidden(true) }
            .clipShape(.rect(cornerRadius: 25, style: .continuous))
        }
        .buttonStyle(.press)
        .titleSizeLimit()
        .accessibilityHint("Opens Create").accessibilityIdentifier("new-video")
        .overlay { pip }
    }

    /// Sits on the card and leans out over the top of it.
    private var pip: some View {
        GeometryReader { card in
            let side = min(card.size.width * 0.41, card.size.height * 1.15)
            PipShow().frame(width: side, height: side)
                .position(x: card.size.width - side / 2 - 2, y: card.size.height - side / 2 - 2)
        }
    }
}

private struct HeroArt: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Palette.dynamic(0xFFE9D0, 0xE3BE98), location: 0), .init(color: Palette.dynamic(0xFFD8B6, 0xD9A67C), location: 0.6),
                               .init(color: Palette.dynamic(0xFFB27E, 0xCB8657), location: 1)],
                       startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))
            .overlay {
                // Drawn on a 170 by 130 grid that fills the right half of the card.
                Canvas { canvas, size in
                    let scale = size.height / 130
                    canvas.translateBy(x: size.width * 0.73 - 85 * scale, y: 0)
                    canvas.scaleBy(x: scale, y: scale)
                    for (start, bend, end) in [((3.0, 130.0), (50.0, 16.0), (166.0, 5.0)), ((28, 130), (70, 33), (175, 31))] {
                        var path = Path()
                        path.move(to: CGPoint(x: start.0, y: start.1))
                        path.addQuadCurve(to: CGPoint(x: end.0, y: end.1), control: CGPoint(x: bend.0, y: bend.1))
                        canvas.stroke(path, with: .color(.white.opacity(0.6)), lineWidth: 1.4)
                    }
                    for (x, y, radius, colour) in [(28.0, 22.0, 12.0, Color.white), (148, 77, 10, .white), (39, 68, 8, Palette.apricot)] {
                        canvas.fill(Self.sparkle(at: CGPoint(x: x, y: y), radius), with: .color(colour))
                    }
                }
            }
    }

    private static func sparkle(at centre: CGPoint, _ radius: Double) -> Path {
        Path { path in
            path.move(to: CGPoint(x: centre.x, y: centre.y - radius))
            for (x, y) in [(radius, 0.0), (0, radius), (-radius, 0), (0, -radius)] {
                path.addQuadCurve(to: CGPoint(x: centre.x + x, y: centre.y + y), control: centre)
            }
        }
    }
}

// MARK: Up next

/// The one thing most worth doing now.
enum UpNext {
    case job(ProcessingJob)
    case project(ProjectDocument)

    var id: ProjectID {
        switch self {
        case .job(let job): job.id
        case .project(let project): project.id
        }
    }

    /// Nothing is waiting, so the section invites the next version instead.
    var isFinished: Bool { if case .project(let project) = self { project.isCurrentRevisionSaved } else { false } }
}

extension AppModel {
    var upNext: UpNext? {
        if let failed = queue.jobs.first(where: { $0.failure != nil }) { return .job(failed) }
        let unsaved = projects.filter { !$0.isCurrentRevisionSaved }
        if let problem = unsaved.first(where: { $0.briefResults.contains(where: \.needsAttention) }) { return .project(problem) }
        if let job = queue.jobs.first(where: \.isRunning) ?? queue.jobs.first { return .job(job) }
        return (unsaved.first ?? projects.first).map(UpNext.project)
    }
}

private struct UpNextCard: View {
    let next: UpNext
    let height: CGFloat
    @Environment(AppModel.self) private var app

    var body: some View {
        switch next {
        case .project(let project):
            Button { app.open(project.id) } label: {
                card(cover: project.coverFrame, chip: project.statusText, symbol: project.statusSymbol, title: project.title, meta: project.metaText)
            }
            .buttonStyle(.press).projectMenu(project)
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(project.title), \(project.statusText), \(project.metaText)")
            .accessibilityIdentifier("up-next")
        case .job(let job):
            Button { app.sheet = .processing([job.id]) } label: {
                card(cover: job.coverFrame, chip: job.statusText, symbol: job.failure == nil ? "waveform" : "exclamationmark.triangle.fill",
                     title: job.title, meta: TimeText.clock(job.clips.reduce(0) { $0 + $1.selection.duration.seconds }) + " of footage")
            }
            .buttonStyle(.press)
        }
    }

    private func card(cover: (SourceAsset, MediaTime)?, chip: String, symbol: String, title: String, meta: String) -> some View {
        FrameImage(url: cover.map { app.original($0.0) }, time: cover?.1 ?? .zero, height: height, findsFace: true)
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.38), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .topLeading) { Chip(text: chip, symbol: symbol).padding(14) }
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).trimType(.sheet).lineLimit(1)
                        Text(meta).trimType(.small)
                    }
                    Spacer()
                    Image(systemName: "play.fill").font(.system(size: 18)).foregroundStyle(Palette.ink)
                        .frame(width: 49, height: 49).background(.white, in: .circle)
                }
                .foregroundStyle(.white).padding(16)
            }
            .frame(height: height)
            .clipShape(.rect(cornerRadius: 25, style: .continuous))
            .titleSizeLimit()
    }
}

// MARK: Empty

private struct EmptyStudio: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Make your first cut")
            Text("Bring in a clip with the pauses and retakes left in. Pip makes the first cut and you decide the rest.")
                .trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
            CreateTiles()
            if Sample.isAvailable {
                ListBox {
                    ActionRow("Try a sample", detail: "A coffee ad, ready to edit", token: Token("cup.and.saucer.fill", tint: .butter)) { app.openSample() }
                }
            }
        }
    }
}

// MARK: Project pieces

extension ProjectDocument {
    /// A frame from the cut itself, just after it starts.
    var coverFrame: (SourceAsset, MediaTime)? {
        guard let clip = timeline.clips.first, let asset = material.asset(clip.assetID) else { return nil }
        return (asset, clip.source.start + MediaTime.milliseconds(min(450, Int64(clip.source.duration.seconds * 500))))
    }

    private var problem: RequirementResult? { briefResults.first(where: \.needsAttention) }

    var statusText: String {
        if isCurrentRevisionSaved { return "Saved" }
        if let problem {
            if case .checkManually = problem.status { return "Check the brief" }
            return "Brief needs a look"
        }
        return "Ready to review"
    }

    var statusSymbol: String { isCurrentRevisionSaved ? "checkmark" : problem == nil ? "sparkles" : "exclamationmark.circle.fill" }

    var metaText: String {
        let length = TimeText.clock(timeline.duration)
        if isCurrentRevisionSaved { return "\(length) · Version \(version.number)" }
        let brief = briefResults.filter(\.needsAttention).count
        if brief > 0 { return "\(length) · \(TimeText.count(brief, "brief item")) to check" }
        let open = openReviewItems.count
        return open == 0 ? "\(length) · Ready to save" : "\(length) · \(TimeText.count(open, "moment")) to check"
    }
}

extension ProcessingJob {
    var coverFrame: (SourceAsset, MediaTime)? { clips.first.map { ($0.asset, $0.selection.start + .milliseconds(300)) } }

    var statusText: String {
        switch stage {
        case .waiting: "Waiting its turn"
        case .downloading: "Downloading speech files"
        case .listening: "Listening"
        case .watching: "Watching the quiet parts"
        case .cutting: "Making the cut"
        case .failed: "Needs a look"
        }
    }
}

struct ProjectCover: View {
    let project: ProjectDocument
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.open(project.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                FrameImage(url: project.coverFrame.map { app.original($0.0) }, time: project.coverFrame?.1 ?? .zero, height: 150)
                    .aspectRatio(0.76, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) { TimeBadge(seconds: project.timeline.duration.seconds).padding(7) }
                    .clipShape(.rect(cornerRadius: 17, style: .continuous))
                Text(project.title).trimType(.smallBold).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.press).projectMenu(project)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(project.title), \(TimeText.clock(project.timeline.duration))")
    }
}

/// The same choices as holding a project's cover, for people who don't know to hold it.
struct ProjectOptions: View {
    let project: ProjectDocument

    var body: some View {
        Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).foregroundStyle(Palette.text)
            .frame(width: 44, height: 44).contentShape(Rectangle())
            .modifier(ProjectMenu(project: project, isButton: true))
            .accessibilityLabel("Project options")
    }
}

extension View {
    func projectMenu(_ project: ProjectDocument) -> some View { modifier(ProjectMenu(project: project)) }
}

private struct ProjectMenu: ViewModifier {
    let project: ProjectDocument
    var isButton = false
    @Environment(AppModel.self) private var app
    @State private var isRenaming = false
    @State private var title = ""

    func body(content: Content) -> some View {
        Group {
            if isButton { Menu { choices } label: { content } } else { content.contextMenu { choices } }
        }
        .alert("Rename project", isPresented: $isRenaming) {
            TextField("Name", text: $title)
            Button("Save") { app.rename(project.id, to: title) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private var choices: some View {
        Button("Rename", systemImage: "pencil") { (title, isRenaming) = (project.title, true) }
        Button("Duplicate", systemImage: "plus.square.on.square") { app.duplicate(project.id) }
        if !project.exports.isEmpty { Button("Saved versions", systemImage: "film.stack") { app.sheet = .versions(project.id) } }
        #if DEBUG
        // For whoever is testing on a real iPhone. See TestReport.
        Button("Copy test report", systemImage: "doc.on.clipboard") {
            UIPasteboard.general.string = TestReport.text(for: project)
            app.say("Test report copied")
        }
        #endif
        Button("Delete", systemImage: "trash", role: .destructive) { app.delete(project.id) }
    }
}
