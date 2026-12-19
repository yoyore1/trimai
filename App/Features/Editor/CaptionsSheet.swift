import SwiftUI
import TrimCore

struct CaptionsSheet: View {
    let editor: EditorModel
    @State private var word: CaptionWord?
    @State private var text = ""

    var body: some View {
        let captions = editor.state.captions
        SheetPage(title: "Captions") {
            ListBox {
                ToggleRow("Show captions", detail: "Added to the video when you save", token: Token("captions.bubble.fill", tint: .mint), isOn: Binding {
                    captions.isOn
                } set: { editor.apply([.setCaptions($0)], $0 ? "Turned captions on" : "Turned captions off", feedback: nil) })
            }
            if editor.material.segments.allSatisfy(\.words.isEmpty) {
                Notice(text: "No words could be read from this video, so there’s nothing to caption.", tone: .calm).padding(.top, 12)
            }
            if captions.isOn {
                label("Style")
                Segments(options: [(.classic, "Classic"), (.box, "Box"), (.highlight, "Highlight")],
                         selection: Binding { captions.style } set: { editor.apply([.setCaptionStyle($0)], "Changed the caption style", feedback: nil) })
                label("Position")
                Segments(options: [(.top, "Top"), (.middle, "Middle"), (.bottom, "Bottom")],
                         selection: Binding { captions.placement } set: { editor.apply([.setCaptionPlacement($0)], "Moved the captions", feedback: nil) })
                label("Words")
                Text("Tap a word to fix its spelling. The sound doesn’t change.").trimType(.small).foregroundStyle(Palette.dim).padding(.bottom, 10)
                lines(editor.project.captionLines)
            }
        }
        .alert("Fix a word", isPresented: Binding { word != nil } set: { if !$0 { word = nil } }, presenting: word) { word in
            TextField("Word", text: $text).autocorrectionDisabled()
            Button("Save") { editor.apply([.correctCaption(word.id, text)], "Fixed a caption") }
            if editor.state.captions.corrections[word.id] != nil {
                Button("Use what was heard") { editor.apply([.correctCaption(word.id, nil)], "Reset a caption") }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).trimType(.bodyBold).foregroundStyle(Palette.text).padding(.top, 18).padding(.bottom, 8)
    }

    private func lines(_ lines: [CaptionLine]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(lines, id: \.range.start) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(TimeText.clock(line.range.start)).trimType(.caption).foregroundStyle(Palette.dim).monospacedDigit().frame(width: 38, alignment: .leading)
                    Flow(spacing: 5) {
                        ForEach(line.words, id: \.id) { word in
                            Button { (text, self.word) = (word.text, word) } label: {
                                Text(word.text).trimType(.body)
                                    .foregroundStyle(editor.state.captions.corrections[word.id] == nil ? Palette.text : Palette.action)
                                    .padding(.horizontal, 9).frame(minHeight: 38)
                                    .background(Palette.card, in: .rect(cornerRadius: 10, style: .continuous))
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.press).accessibilityHint("Fixes this word")
                        }
                    }
                }
            }
        }
    }
}

/// Lays words out like text, starting a new line when one is full.
struct Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(subviews, width)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(_ subviews: Subviews, _ width: CGFloat) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
