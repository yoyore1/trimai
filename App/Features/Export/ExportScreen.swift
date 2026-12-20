import SwiftUI
import TrimCore
import TrimMedia

/// Renders the version on screen, checks the file, and only then calls it saved.
struct ExportScreen: View {
    private enum Work: Equatable { case ready, rendering(Double), failed(String) }

    let id: ProjectID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var work = Work.ready
    @State private var task: Task<Void, Never>?
    @State private var quality = SaveQuality.standard
    @State private var offered: [(quality: SaveQuality, size: CGSize)] = []
    @State private var hasPickedQuality = false
    @State private var belowHeight: CGFloat = 190

    var body: some View {
        if let project = app.project(id) {
            VStack(spacing: 0) {
                ScreenHeader(title: "Export") { ProjectOptions(project: project) }
                GeometryReader { space in
                    ScrollView {
                        VStack(spacing: 0) {
                            // The video gets whatever room the rest leaves.
                            MiniPlayer(plan: app.plan(for: project), height: max(240, space.size.height - belowHeight - 22)).padding(.top, 8).padding(.bottom, 14)
                            details(project).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowHeight = $0 }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
                }
                footer(project).padding(.horizontal, 20).padding(.bottom, 8)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .onDisappear { task?.cancel() }
            .task(id: project.state) {
                offered = (try? await CutRenderer.qualities(for: app.plan(for: project))) ?? []
                #if DEBUG
                // The sample is too small to have anything to choose from.
                if UserDefaults.standard.bool(forKey: "TrimPretendSharp") { offered = SaveQuality.allCases.map { ($0, CGSize(width: $0.side, height: $0.side * 16 / 9)) } }
                #endif
                if !hasPickedQuality, let saved = project.exports.last(where: { isSaved($0, project) }) { quality = Self.quality(of: saved) }
                if !offered.contains(where: { $0.quality == quality }) { quality = .standard }
            }
        }
    }

    private var isRendering: Bool { if case .rendering = work { true } else { false } }

    private func details(_ project: ProjectDocument) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(project.title) · V\(project.version.number)").trimType(.bodyBold).foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                Text(measurements(project)).trimType(.small).foregroundStyle(Palette.dim).monospacedDigit()
            }
            Segments(options: [(false, "Clean video"), (true, "With captions")], selection: captions(project)).disabled(isRendering)
            qualityRow(project)
            if project.state.brief != nil {
                let results = project.briefResults
                let open = results.filter(\.needsAttention)
                ListBox {
                    ActionRow(open.isEmpty ? "Brief checked" : open.count == 1 ? open[0].requirement.title : "\(open.count) things to check",
                              detail: open.isEmpty ? "\(results.count) of \(TimeText.count(results.count, "requirement")) met" : "Review this before you send it",
                              token: Token(image: "TrimScout", tint: .lilac, size: 35)) { dismiss() }
                }
            }
            if case .failed(let reason) = work { Notice(text: reason) }
        }
        .padding(.bottom, 8)
    }

    /// One row, already set to what's right for nearly everyone.
    @ViewBuilder private func qualityRow(_ project: ProjectDocument) -> some View {
        if offered.count > 1 {
            ListBox {
                MenuRow(token: Token("sparkles.tv"), title: "Quality",
                        detail: "\(quality == .standard ? "Recommended · about" : "About") \(megabytes(quality, project))",
                        choice: offered.first { $0.quality == quality }.map { short($0.quality, $0.size) } ?? "", id: "quality") {
                    Picker("Quality", selection: Binding { quality } set: { (quality, hasPickedQuality) = ($0, true) }) {
                        ForEach(offered.reversed(), id: \.quality) { choice in
                            Text(name(choice.quality, choice.size)).tag(choice.quality)
                        }
                    }
                }
                .disabled(isRendering)
            }
        }
    }

    private func name(_ quality: SaveQuality, _ size: CGSize) -> String {
        switch quality {
        case .ultra: "4K, sharpest"
        case .standard: "\(short(quality, size)) (Recommended)"
        case .small: "\(short(quality, size)), smaller file"
        }
    }

    private func short(_ quality: SaveQuality, _ size: CGSize) -> String { quality == .ultra ? "4K" : "\(Int(min(size.width, size.height)))p" }

    private func megabytes(_ quality: SaveQuality, _ project: ProjectDocument) -> String {
        // It's an estimate, so no decimals that look exact.
        let size = quality.bytesPerSecond * project.timeline.duration.seconds / 1_000_000
        return size < 1000 ? "\(max(1, Int(size.rounded()))) MB" : "\((size / 1000).formatted(.number.precision(.fractionLength(1)))) GB"
    }

    @ViewBuilder private func footer(_ project: ProjectDocument) -> some View {
        VStack(spacing: 8) {
            if case .rendering(let progress) = work {
                Meter(share: progress).animation(.linear(duration: 0.15), value: progress)
                    .accessibilityElement().accessibilityLabel("Saving").accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
                Text(progress < 0.97 ? "Making your video…" : "Checking the file…").trimType(.small).foregroundStyle(Palette.dim)
                Button("Cancel") { task?.cancel() }.buttonStyle(.soft)
            } else if let saved = savedExport(project) {
                Button("See saved version") { app.path.append(.saved(id, saved.id)) }.buttonStyle(.primary)
            } else {
                let hasProblem = project.briefResults.contains(where: \.needsAttention)
                Button { save(project) } label: {
                    Label(hasProblem ? "Save anyway" : "Save version \(project.version.number)", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.primary).accessibilityIdentifier("save-version")
                Text(project.state.captions.isOn ? "Captions become part of the picture." : "No logo or watermark.")
                    .trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
            }
        }
        .padding(.top, 4)
    }

    private func measurements(_ project: ProjectDocument) -> String {
        let length = TimeText.clock(project.timeline.duration)
        return offered.first { $0.quality == quality }.map { "\(length) · \(short(quality, $0.size))" } ?? length
    }

    private static func quality(of record: ExportRecord) -> SaveQuality { record.quality.flatMap(SaveQuality.init) ?? .standard }

    private func isSaved(_ record: ExportRecord, _ project: ProjectDocument) -> Bool {
        record.revisionID == project.version.currentRevisionID && FileManager.default.fileExists(atPath: app.storage.export(record, of: id).path)
    }

    /// Nil when this exact edit hasn't been saved in this quality, or its file has gone.
    private func savedExport(_ project: ProjectDocument) -> ExportRecord? {
        project.exports.last { isSaved($0, project) && Self.quality(of: $0) == quality }
    }

    private func captions(_ project: ProjectDocument) -> Binding<Bool> {
        Binding { project.state.captions.isOn } set: { isOn in
            var next = project
            do {
                // The file that was already saved keeps its own version.
                if next.isCurrentRevisionSaved { try next.makeVersion() }
                try next.apply([.setCaptions(isOn)], summary: isOn ? "Turned captions on" : "Turned captions off")
                app.save(next)
            } catch { app.say(EditorModel.words(for: error)) }
        }
    }

    private func save(_ project: ProjectDocument) {
        let plan = app.plan(for: project)
        let revision = project.version.currentRevisionID
        let quality = quality
        let file = freeName(for: project)
        work = .rendering(0)
        UIApplication.shared.isIdleTimerDisabled = true
        let background = UIApplication.shared.beginBackgroundTask(withName: "Save video") { task?.cancel() }
        task = Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                UIApplication.shared.endBackgroundTask(background)
            }
            do {
                let made = try await CutExporter.export(plan, to: file, quality: quality) { progress in
                    Task { @MainActor in if case .rendering(let now) = work, progress > now { work = .rendering(progress) } }
                }
                guard var latest = app.project(id) else { return }
                try latest.recordExport(revision: revision, fileName: made.url.lastPathComponent, duration: made.duration, date: Date(), quality: quality.rawValue)
                guard app.save(latest), let record = latest.exports.last else {
                    work = .failed("Your iPhone is out of storage. Free some space and try again.")
                    return
                }
                Feedback.send(.saved)
                work = .ready
                app.path = [.editor(id), .saved(id, record.id)]
            } catch is CancellationError {
                work = .ready
            } catch {
                TestNotes.add("Saving failed: \(error)")
                work = .failed(Self.words(for: error))
            }
        }
    }

    /// A saved file is never written over, even when an undo brings back the same name.
    private func freeName(for project: ProjectDocument) -> URL {
        let folder = app.storage.exportFolder(id)
        var name = project.exportFileName(handle: app.preferences.fileHandle)
        // Two files of the same edit have to be told apart.
        if quality != .standard, let size = offered.first(where: { $0.quality == quality })?.size { name = name.replacingOccurrences(of: ".mp4", with: "-\(short(quality, size)).mp4") }
        let taken = Set(project.exports.map(\.fileName))
        func isFree(_ name: String) -> Bool {
            !taken.contains(name) && !FileManager.default.fileExists(atPath: folder.appending(path: name).path)
        }
        var (free, copy) = (name, 2)
        while !isFree(free) {
            free = name.replacingOccurrences(of: ".mp4", with: "-\(copy).mp4")
            copy += 1
        }
        return folder.appending(path: free)
    }

    private static func words(for error: Error) -> String {
        switch error {
        case ExportError.noSpace: "Your iPhone is out of storage. Free some space and try again."
        case RenderError.missingFootage: "The original clip is missing. Go back and find it, then try again."
        case ExportError.didNotCheckOut(let reason):
            "The finished file didn’t pass its check, so it wasn’t kept. Your edit is safe. Try again." + testDetail(reason)
        default: "That video couldn’t be made. Your edit is safe. Try again." + testDetail("\(error)")
        }
    }

    /// A test build says which check it was, so a problem that only shows on a real iPhone can be fixed.
    private static func testDetail(_ reason: String) -> String {
        #if DEBUG
        return " Test build: \(reason)."
        #else
        return ""
        #endif
    }
}

struct SavedScreen: View {
    let id: ProjectID
    let export: ExportID
    @Environment(AppModel.self) private var app
    @State private var isSharing = false
    @State private var isFiling = false
    @State private var isSaving = false
    @State private var outcome: Delivery?

    var body: some View {
        if let project = app.project(id), let record = project.exports.first(where: { $0.id == export }) {
            let file = app.storage.export(record, of: id)
            Page(title: "Saved") {
                summary(record, number: project.version(record.versionID)?.number ?? 1).padding(.bottom, 16)
                Button { Task { await savePhotos(file) } } label: {
                    if isSaving { ProgressView().tint(Palette.onApricot) } else { Text(outcome == .savedToPhotos ? "In your Photos" : "Save to Photos") }
                }
                .buttonStyle(.primary).disabled(isSaving || outcome == .savedToPhotos)
                HStack(spacing: 10) {
                    Button("Save to Files") { isFiling = true }
                    Button("Share") { isSharing = true }
                }
                .buttonStyle(.soft).padding(.top, 10)
                if let outcome, let words = words(outcome) {
                    Notice(text: words, tone: outcome == .refused || outcome == .failed ? .warning : .calm).padding(.top, 12)
                }
                SectionTitle("What’s next")
                next(project, record)
            } footer: {
                Button("Back to Studio") { app.tab = .studio; app.path = [] }.buttonStyle(.soft).padding(.top, 8)
            }
            .sheet(isPresented: $isSharing) { ShareSheet(url: file) { outcome = $0 }.presentationDetents([.medium, .large]) }
            .sheet(isPresented: $isFiling) { FileSaver(url: file) { outcome = $0 }.ignoresSafeArea() }
        }
    }

    private func summary(_ record: ExportRecord, number: Int) -> some View {
        VStack(spacing: 6) {
            Image("TrimPipCoffee").resizable().scaledToFit().frame(height: 170).accessibilityHidden(true)
            Text("Version \(number) saved!").trimType(.screen).foregroundStyle(Palette.text).titleSizeLimit()
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("saved-title")
            Text(record.fileName).trimType(.smallBold).foregroundStyle(Palette.text).accessibilityIdentifier("file-name")
            Text("\(TimeText.clock(record.duration)) · Kept in TrimAI").trimType(.small).foregroundStyle(Palette.dim)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func next(_ project: ProjectDocument, _ record: ExportRecord) -> some View {
        ListBox {
            if let ready = app.projects.first(where: { $0.id != id && !$0.isCurrentRevisionSaved }) {
                ActionRow("Open \(ready.title)", detail: ready.metaText, token: Token("sparkles", tint: .mint)) { app.open(ready.id) }
            }
            ActionRow("Make another version", detail: "Try a different hook or captions", token: Token("plus.square.on.square", tint: .peach)) {
                var copy = project
                guard (try? copy.makeVersion()) != nil, app.save(copy) else { return }
                app.path = [.editor(id)]
            }
            .accessibilityIdentifier("another-version")
            ActionRow("Use this style again", detail: "Pace, shape and captions for your next video", token: Token("paintbrush.fill", tint: .butter)) {
                app.preferences.style = record.state.style
                app.path = []
                app.sheet = .create
                app.say("Your next video starts with this style")
            }
            ActionRow("View saved versions", token: Token("film.stack", tint: .neutral)) { app.sheet = .versions(id) }
        }
    }

    private func savePhotos(_ file: URL) async {
        isSaving = true
        outcome = await PhotoSaver.save(file)
        isSaving = false
    }

    private func words(_ outcome: Delivery) -> String? {
        switch outcome {
        case .savedToPhotos: "Saved to Photos."
        case .savedToFiles: "Saved to Files."
        case .handedTo(let name): name.map { "Handed to \($0). Check there that it was sent." } ?? "Handed to the other app. Check there that it was sent."
        case .cancelled: nil
        case .refused: "TrimAI isn’t allowed to add to Photos. You can change that in Settings, or use Save to Files."
        case .failed: "That didn’t work. Your video is still safe in TrimAI."
        }
    }
}
