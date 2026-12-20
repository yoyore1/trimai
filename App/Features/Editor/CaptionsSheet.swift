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
                ChoiceGrid(options: [(.classic, "Classic"), (.box, "Box"), (.highlight, "Highlight"), (.bold, "Bold"), (.marker, "Marker"), (.word, "One word")],
                           selection: Binding { captions.style } set: { editor.apply([.setCaptionStyle($0)], "Changed the caption style", feedback: nil) }) { CaptionSample(style: $0) }
                let letters = editor.shown.captions
                label("Font")
                FontRow(font: letters.font) { editor.live([.setCaptionLetters(font: $0, colour: letters.colour)], "Changed the caption font") }
                label("Color")
                ColourRow(colour: letters.letters, box: letters.style == .box ? WordColour.ink : nil) {
                    editor.live([.setCaptionLetters(font: letters.font, colour: $0)], "Changed the caption color")
                }
                label("Position")
                // Captions that were dragged or pinched aren't any of these, until one is chosen again.
                Segments(options: [(CaptionPlacement?.some(.top), "Top"), (.some(.middle), "Middle"), (.some(.bottom), "Bottom")], selection: Binding {
                    captions.spot == nil ? captions.placement : nil
                } set: { if let place = $0 { editor.apply([.setCaptionPlacement(place)], "Moved the captions", feedback: nil) } })
                label("Size")
                Segments(options: [(Int?.some(75), "Small"), (.some(100), "Medium"), (.some(135), "Large")], selection: Binding {
                    [75, 100, 135].first { $0 == captions.scale ?? 100 }
                } set: { if let size = $0 { editor.apply([.setCaptionSpot(captions.spot, scale: size)], "Changed the caption size", feedback: nil) } })
                Text("You can also drag and pinch them right on the video.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 10)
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
                    Text(TimeText.clock(line.range.start)).trimType(.caption).foregroundStyle(Palette.dim).monospacedDigit().fixedSize().frame(minWidth: 38, alignment: .leading)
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

/// What a caption style looks like, small enough for a button.
private struct CaptionSample: View {
    let style: CaptionStyle

    var body: some View {
        Group {
            switch style {
            case .classic: Text("So good").shadow(color: .black, radius: 2)
            case .box: Text("So good").padding(.horizontal, 7).padding(.vertical, 2).background(.black.opacity(0.7), in: .rect(cornerRadius: 6))
            case .highlight: Text("So \(Text("good").foregroundStyle(Palette.apricot))").shadow(color: .black, radius: 2)
            case .bold: Text("SO \(Text("GOOD").foregroundStyle(Color(hex: 0xFFDC3C)))").trimType(.bodyBold, size: 17)
            case .marker: HStack(spacing: 4) { Text("So"); Text("good").foregroundStyle(Palette.ink).padding(.horizontal, 4).background(Palette.apricot, in: .rect(cornerRadius: 4)) }
            case .word: Text("good").trimType(.bodyBold, size: 21)
            }
        }
        .trimType(.bodyBold, size: 14).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity).frame(height: 46).background(Color(hex: 0x4A4650), in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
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
