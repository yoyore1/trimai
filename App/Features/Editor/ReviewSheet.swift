import SwiftUI
import TrimCore

/// Only the moments that really need a person. Anything else stays out of the way.
struct ReviewSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var playing: PreviewRequest?

    var body: some View {
        let items = editor.project.openReviewItems
        SheetPage(title: "Check the moments") {
            if items.isEmpty {
                SheetCopy("That’s everything. Your cut is ready to save.")
            } else {
                SheetCopy("Keep the good parts. Change anything you don’t love.")
                VStack(spacing: 12) { ForEach(items) { card($0) } }
            }
            others(items).padding(.top, items.isEmpty ? 0 : 12)
            Button { dismiss() } label: { Label("Done reviewing", systemImage: "checkmark") }.buttonStyle(.primary).padding(.top, 14).accessibilityIdentifier("done-reviewing")
        }
        .sheet(item: $playing) { PreviewSheet(request: $0) }
    }

    /// The opening and the brief stay one tap away, unless one of them is already being asked about.
    @ViewBuilder private func others(_ items: [ReviewItem]) -> some View {
        let hook = items.contains { $0.kind == .takes(TakeGroup.opening) } ? nil : editor.project.hook
        let checks = editor.project.briefResults
        let isBriefFine = !checks.isEmpty && !checks.contains(where: \.needsAttention)
        if hook != nil || isBriefFine {
            ListBox {
                if let hook {
                    ActionRow("Opening line", detail: "Hook \(hook.number) of \(hook.count) · Compare takes", token: Token("square.3.layers.3d")) { editor.sheet = .hooks }
                }
                if isBriefFine {
                    ActionRow("Brand brief", detail: checks.count == 1 ? "The check passed" : "All \(checks.count) checks passed", token: Token(image: "TrimScout", tint: .lilac)) { editor.sheet = .brief }
                }
            }
        }
    }

    @ViewBuilder private func card(_ item: ReviewItem) -> some View {
        switch item.kind {
        case .quietMoment(let id):
            if let segment = editor.material.segment(id) {
                box(segment, title: "A quiet moment", detail: "Nobody’s talking here, so Pip kept it in case it’s your shot.") {
                    Button("Cut it") { decide(item, [.removeRange(id)], "Cut a quiet moment", .cut) }
                    Button("Keep this") { decide(item, [.keepRange(id)], "Kept a quiet moment", .choice) }
                }
            }
        case .takes(let id):
            if let group = editor.material.takeGroup(id), let chosen = editor.state.chosenTakes[id], let segment = editor.material.segment(chosen) {
                box(segment, title: "\(group.takes.count) takes say different things", detail: "This one is in the cut: \(editor.material.label(ofTake: chosen))") {
                    if id == TakeGroup.opening {
                        Button("Compare them") { mark(item); editor.sheet = .hooks }
                    } else if let other = group.takes.first(where: { $0 != chosen }) {
                        Button("Use the other") { decide(item, [.chooseTake(group: id, take: other)], "Switched takes", .cut) }
                    }
                    Button("Keep this") { mark(item) }
                }
            }
        case .unsureLine(let id):
            if let segment = editor.material.segment(id) {
                box(segment, title: "Does this line belong?", detail: "\(segment.label) Pip wasn’t sure, so it stayed in.") {
                    Button("Cut it") { decide(item, [.removeRange(id)], "Cut a line", .cut) }
                    Button("Keep this") { decide(item, [.keepRange(id)], "Kept a line", .choice) }
                }
            }
        case .droppedLine(let id):
            if let segment = editor.material.segment(id) {
                box(segment, title: "This line isn’t in the cut", detail: "\(segment.label) was filmed with the other take.") {
                    Button("Leave it out") { mark(item) }
                    Button("Restore") { decide(item, [.restoreRange(id)], "Restored a line", .choice) }
                }
            }
        case .clippedWord(let id, let wordID):
            if let segment = editor.material.segment(id), let word = segment.words.first(where: { $0.id == wordID }) {
                box(segment, title: "“\(word.text)” is cut short", detail: "The edge of this part lands in the middle of the word.") {
                    Button("Leave it") { mark(item) }
                    Button("Fix it") {
                        let trim = editor.state.edits[id]?.trim ?? segment.range
                        let whole = MediaRange(start: min(trim.start, word.range.start), end: max(trim.end, word.range.end))
                        decide(item, [.trimRange(id, to: whole)], "Fixed a clipped word", .choice)
                    }
                }
            }
        case .requirement(let id):
            if let result = editor.project.briefResults.first(where: { $0.requirement.id == id }) {
                HStack(spacing: 12) {
                    Image("TrimScout").resizable().scaledToFit().frame(width: 44, height: 44).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.requirement.title).trimType(.bodyBold).foregroundStyle(Palette.text)
                        Text("From your brief").trimType(.small).foregroundStyle(Palette.dim)
                    }
                    Spacer(minLength: 0)
                    Button("Open") { editor.sheet = .brief }.buttonStyle(.textLink)
                }
                .padding(14).background(Palette.card, in: .rect(cornerRadius: 20, style: .continuous))
            }
        }
    }

    private func box<Actions: View>(_ segment: SourceSegment, title: String, detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Button { playing = editor.preview(segment, title: title) } label: {
                    FrameImage(url: editor.material.asset(segment.assetID).map(editor.app.original), time: segment.range.start + .milliseconds(400), height: 78)
                        .frame(width: 58, height: 76).clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .overlay { Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(.white).padding(9).background(.black.opacity(0.45), in: .circle) }
                }
                .buttonStyle(.press).accessibilityLabel("Play it")
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).trimType(.bodyBold).foregroundStyle(Palette.text)
                    Text(detail).trimType(.small).foregroundStyle(Palette.dim).lineLimit(4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) { actions() }.buttonStyle(.soft)
        }
        .padding(14).background(Palette.card, in: .rect(cornerRadius: 20, style: .continuous))
    }

    private func decide(_ item: ReviewItem, _ operations: [EditOperation], _ summary: String, _ feedback: Feedback.Event) {
        withAnimation(.trimQuick) { _ = editor.apply(operations + [.markReviewed(item.id)], summary, feedback: feedback) }
    }

    private func mark(_ item: ReviewItem) {
        withAnimation(.trimQuick) { _ = editor.apply([.markReviewed(item.id)], "Checked a moment") }
    }
}
