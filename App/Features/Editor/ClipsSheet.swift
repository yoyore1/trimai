import PhotosUI
import SwiftUI
import TrimCore
import TrimMedia

/// Product shots and other clips or photos, shown while the voice carries on.
struct ClipsSheet: View {
    let editor: EditorModel
    /// Opens on this one.
    var id: InsertID?
    @State private var picked: PhotosPickerItem?
    @State private var isAdding = false
    @State private var problem: String?
    @State private var draft: Insert?
    @State private var settled: Insert?
    @State private var start = 0.0
    @State private var length = 3.0
    @State private var from = 0.0

    var body: some View {
        SheetPage(title: draft == nil ? "Clips and photos" : draft?.file.duration == nil ? "Photo" : "Clip") {
            if draft != nil { form } else { list }
        }
        .onChange(of: picked) { if let picked { add(picked) } }
        .onAppear { if let id, let insert = editor.state.inserts?.first(where: { $0.id == id }) { open(insert) } }
    }

    // MARK: What's there

    @ViewBuilder private var list: some View {
        let placed = editor.state.placedInserts(in: editor.material)
        let hidden = (editor.state.inserts ?? []).filter { insert in !placed.contains { $0.item.id == insert.id } }
        SheetCopy("Show your product or anything else while your voice carries on. " + (editor.isWholeSelected ? "It goes on the whole video."
                : "It goes in where you are in the video, at \(TimeText.clock(editor.player.time))."))
        if let problem { Notice(text: problem).padding(.bottom, 12) }
        if !placed.isEmpty || !hidden.isEmpty {
            ListBox {
                ForEach(placed, id: \.item.id) { insert in
                    ActionRow(Self.name(insert.item), detail: "\(TimeText.clock(insert.range.start)) to \(TimeText.clock(insert.range.end)) · \(insert.item.onTop == nil ? "Full screen" : "On top")", token: Self.token(insert.item)) { open(insert.item) }
                }
                ForEach(hidden) { insert in
                    ActionRow(Self.name(insert), detail: "Hidden, because its part was cut", token: Self.token(insert)) { open(insert) }
                }
            }
            .padding(.bottom, 14)
        }
        PhotosPicker(selection: $picked, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
            if isAdding { ProgressView().tint(Palette.onApricot) } else { Label("Choose a clip or photo", systemImage: "plus") }
        }
        .buttonStyle(.primary).disabled(isAdding).accessibilityIdentifier("add-clip")
    }

    private static func name(_ insert: Insert) -> String { insert.file.duration == nil ? "Photo" : "Clip" }
    private static func token(_ insert: Insert) -> Token { Token(insert.file.duration == nil ? "photo" : "film", tint: .lilac) }

    private func add(_ item: PhotosPickerItem) {
        (isAdding, problem) = (true, nil)
        let at = editor.playhead
        editor.app.startAdding()
        Task {
            defer { (isAdding, picked) = (false, nil); editor.app.doneAdding() }
            do {
                let file = try await editor.app.keepInsert(item)
                guard let at else { return }
                let longest = min(file.duration?.seconds ?? 120, editor.timeline.duration.seconds)
                let few = Insert(file: file, at: at, length: MediaTime(rounding: min(3, longest)))
                let insert = editor.isWholeSelected ? few.throughout(editor.timeline.duration) : few
                // It's part of the project from here on, so its copy is kept even if the app closes now.
                if editor.apply([.setInsert(insert)], file.duration == nil ? "Added a photo" : "Added a clip") { open(insert) }
            } catch { problem = AppModel.words(for: error).replacingOccurrences(of: "video", with: "file") }
        }
    }

    private func open(_ insert: Insert) {
        (draft, settled) = (insert, insert)
        start = insert.isWhole == true ? 0 : editor.timeline.time(of: insert.at, in: editor.material)?.seconds ?? 0
        (length, from) = (insert.isWhole == true ? wholeLength(insert) : insert.length.seconds, insert.from.seconds)
    }

    /// How long something for the whole video is seen.
    private func wholeLength(_ insert: Insert) -> Double {
        let whole = editor.timeline.duration.seconds
        return insert.file.duration == nil ? whole : min(insert.length.seconds, whole)
    }

    // MARK: One clip

    @ViewBuilder private var form: some View {
        let whole = editor.timeline.duration.seconds
        let longest = max(min(draft?.file.duration?.seconds ?? whole, whole), 0.5)
        if let plan = preview { MiniPlayer(plan: plan, start: min(start + 0.3, whole), plays: false, height: 250, touch: touch).padding(.bottom, 12) }
        Segments(options: [(false, "Full screen"), (true, "On top")], selection: Binding { draft?.onTop != nil } set: {
            draft?.onTop = $0 ? OnTop() : nil
            settled = current
        })
        if let place = draft?.onTop {
            Text("Drag it anywhere on the picture. Pinch to change its size.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 9)
            SliderRow(title: "Size", says: "\(place.width / 10)%", value: Binding { Double(place.width) } set: {
                draft?.onTop?.width = Int($0)
                settled = current
            }, limits: 100...1000, step: 20)
        }
        if whole > 1 { SliderRow(title: "Starts at", says: TimeText.clock(start), value: $start, limits: 0...max(whole - 0.5, 0.5), step: 0.5) }
        if longest > 0.5 { SliderRow(title: "Stays for", says: Self.seconds(length), value: $length, limits: 0.5...longest, step: 0.5) }
        if let all = draft?.file.duration?.seconds, all - length > 0.5 {
            SliderRow(title: "Start inside the clip", says: Self.seconds(from), value: $from, limits: 0...(all - length), step: 0.25)
        }
        Button("Done") {
            if let insert = current, editor.apply([.setInsert(insert)], "Changed a clip") { draft = nil }
        }
        .buttonStyle(.primary).padding(.top, 14).accessibilityIdentifier("save-clip")
        if let id = draft?.id {
            Button("Remove") { if editor.apply([.removeInsert(id)], "Removed a clip") { draft = nil } }.buttonStyle(.soft).padding(.top, 10)
        }
        Color.clear.frame(height: 0).task(id: current) {
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { settled = current }
        }
    }

    private var touch: MiniPlayer.Touch? {
        guard let draft, draft.onTop != nil else { return nil }
        return MiniPlayer.Touch(item: .insert(draft.id)) { spot, width in
            self.draft?.onTop?.centre = spot
            if let width { self.draft?.onTop?.width = width }
            settled = current
        }
    }

    private static func seconds(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0...2)))) s" }

    private var current: Insert? {
        guard var insert = draft else { return nil }
        if insert.isWhole == true {
            if start < 0.05, abs(length - wholeLength(insert)) < 0.05 {
                insert.from = MediaTime(rounding: from)
                return insert.throughout(editor.timeline.duration)
            }
            insert.isWhole = nil
        }
        let old = editor.timeline.time(of: insert.at, in: editor.material)?.seconds
        if old.map({ abs($0 - start) > 0.05 }) ?? true, let at = editor.point(at: start) { insert.at = at }
        insert.length = MediaTime(rounding: length)
        if let all = insert.file.duration {
            insert.length = min(insert.length, all)
            insert.from = max(.zero, min(MediaTime(rounding: from), all - insert.length))
        }
        return insert
    }

    private var preview: RenderPlan? {
        guard let settled, let next = try? editor.state.applying([.setInsert(settled)], origin: .creator, material: editor.material) else { return nil }
        return editor.plan(for: next)
    }
}

extension AppModel {
    /// Copies a photo or video into the app, untouched.
    func keepInsert(_ item: PhotosPickerItem) async throws -> Insert.File {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let video = try await item.loadTransferable(type: PickedVideo.self) else { throw ImportError.unreadable }
            defer { try? FileManager.default.removeItem(at: video.url) }
            let (asset, _) = try await ClipImporter.keep(video.url, in: storage.originals, origin: .imported)
            return Insert.File(name: asset.fileName, duration: asset.duration)
        }
        guard let data = try await item.loadTransferable(type: Data.self) else { throw ImportError.unreadable }
        let folder = storage.originals
        return try await Task.detached { try Photo.keep(data, in: folder) }.value
    }
}
