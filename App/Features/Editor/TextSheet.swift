import SwiftUI
import TrimCore
import TrimMedia

/// Words on the picture, such as a title or an offer.
struct TextSheet: View {
    let editor: EditorModel
    /// Opens on this one.
    var id: TextID?
    @State private var draft: TextOverlay?
    /// What the preview shows. It follows the draft once typing pauses.
    @State private var settled: TextOverlay?
    @State private var start = 0.0
    @State private var length = 3.0
    @State private var isNew = false
    @FocusState private var isWriting: Bool

    var body: some View {
        SheetPage(title: draft == nil ? "Text" : isNew ? "Add text" : "Edit text") {
            if draft != nil { form } else { list }
        }
        .onAppear {
            if let id, let text = editor.state.texts?.first(where: { $0.id == id }) { open(text) } else if editor.state.texts == nil { add() }
        }
    }

    // MARK: What's there

    @ViewBuilder private var list: some View {
        let placed = editor.state.placedTexts(in: editor.material)
        let hidden = (editor.state.texts ?? []).filter { text in !placed.contains { $0.item.id == text.id } }
        if placed.isEmpty && hidden.isEmpty { SheetCopy("Put a title or an offer on your video.") }
        ListBox {
            ForEach(placed, id: \.item.id) { text in
                ActionRow(text.item.text, detail: "\(TimeText.clock(text.range.start)) to \(TimeText.clock(text.range.end))", token: Token("textformat", tint: .butter)) { open(text.item) }
            }
            ForEach(hidden) { text in
                ActionRow(text.text, detail: "Hidden, because its part was cut", token: Token("textformat")) { open(text) }
            }
        }
        Button { add() } label: { Label("Add text", systemImage: "plus") }.buttonStyle(.primary).padding(.top, 14).accessibilityIdentifier("add-text")
    }

    private func add() {
        guard let at = editor.playhead else { return }
        (isNew, isWriting) = (true, true)
        show(TextOverlay(text: "", at: at, length: MediaTime(rounding: min(3, max(longest, 0.5)))))
    }

    private func open(_ text: TextOverlay) {
        isNew = false
        show(text)
    }

    private func show(_ text: TextOverlay) {
        (draft, settled) = (text, text)
        start = editor.timeline.time(of: text.at, in: editor.material)?.seconds ?? 0
        length = text.length.seconds
    }

    // MARK: One text

    private var longest: Double { min(editor.timeline.duration.seconds, 120) }

    @ViewBuilder private var form: some View {
        let text = Binding { draft?.text ?? "" } set: { typed in
            // The return key is done typing. Long text starts a new line by itself.
            if typed.contains("\n") { isWriting = false }
            draft?.text = String(typed.replacingOccurrences(of: "\n", with: " ").prefix(TextOverlay.longest))
        }
        if let plan = preview {
            MiniPlayer(plan: plan, loop: start...min(start + max(length, 1), editor.timeline.duration.seconds), height: 230,
                       touch: draft.map { draft in MiniPlayer.Touch(item: .text(draft.id)) { spot, size in
                           self.draft?.spot = spot
                           if let size { self.draft?.scale = size }
                           settled = current
                       } })
            Text("Drag the words to move them. Pinch them, or pull the corner, to change the size.").trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 7).padding(.bottom, 12)
        }
        TextField("Your text", text: text, axis: .vertical).trimType(.body).lineLimit(1...3).focused($isWriting).submitLabel(.done)
            .padding(.horizontal, 16).padding(.vertical, 13).background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
            .accessibilityIdentifier("text-words")
        VStack(spacing: 8) {
            Segments(options: [(.card, "White"), (.accent, "Orange"), (.plain, "No box")], selection: choice(\.look, .card))
            // Words that were dragged aren't in any of these places, until one is chosen again.
            Segments(options: [(TextOverlay.Place?.some(.top), "Top"), (.some(.middle), "Middle"), (.some(.bottom), "Low")], selection: Binding {
                draft?.spot == nil ? draft?.place : nil
            } set: { place in
                draft?.spot = nil
                draft?.place = place ?? .top
            })
            Segments(options: [(TextOverlay.Size?.some(.small), "Small"), (.some(.medium), "Medium"), (.some(.large), "Large")], selection: Binding {
                draft?.scale ?? 100 == 100 ? draft?.size : nil
            } set: { size in
                draft?.scale = nil
                draft?.size = size ?? .medium
            })
        }
        .padding(.top, 12)
        if longest > 1 {
            SliderRow(title: "Starts at", says: TimeText.clock(start), value: $start, limits: 0...max(longest - 0.5, 0.5), step: 0.5)
            SliderRow(title: "Stays for", says: "\(length.formatted(.number.precision(.fractionLength(0...1)))) s", value: $length, limits: 0.5...longest, step: 0.5)
        }
        Button(isNew ? "Add text" : "Save") { save() }.buttonStyle(.primary).padding(.top, 14)
            .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("save-text")
        if !isNew, let id = draft?.id {
            Button("Remove") { if editor.apply([.removeText(id)], "Removed text") { draft = nil } }.buttonStyle(.soft).padding(.top, 10)
        }
        Color.clear.frame(height: 0).task(id: current) {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { settled = current }
        }
    }

    private func choice<Value>(_ path: WritableKeyPath<TextOverlay, Value>, _ usual: Value) -> Binding<Value> {
        Binding { draft?[keyPath: path] ?? usual } set: { draft?[keyPath: path] = $0 }
    }

    /// The draft with the sliders' times in it.
    private var current: TextOverlay? {
        guard var text = draft else { return nil }
        let old = editor.timeline.time(of: text.at, in: editor.material)?.seconds
        if old.map({ abs($0 - start) > 0.05 }) ?? true, let at = editor.point(at: start) { text.at = at }
        text.length = MediaTime(rounding: length)
        return text
    }

    private var preview: RenderPlan? {
        guard let settled, !settled.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let next = try? editor.state.applying([.setText(settled)], origin: .creator, material: editor.material) else { return nil }
        return editor.plan(for: next)
    }

    private func save() {
        guard let text = current, editor.apply([.setText(text)], isNew ? "Added text" : "Changed text") else { return }
        isWriting = false
        draft = nil
    }
}
