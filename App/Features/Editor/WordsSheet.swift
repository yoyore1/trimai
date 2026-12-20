import SwiftUI
import TrimCore
import TrimMedia

/// Edit the video by what was said. A tap takes a sentence out or puts it back.
struct WordsSheet: View {
    let editor: EditorModel
    @State private var preview: PreviewRequest?

    var body: some View {
        let sentences = editor.state.sentences(in: editor.material)
        SheetPage(title: "Edit by words") {
            if sentences.isEmpty {
                Notice(text: "No words could be read from this video, so there’s nothing to edit here. Use Cuts instead.", tone: .calm)
            } else {
                SheetCopy("Tap a sentence to cut it or bring it back. Your video is \(TimeText.clock(editor.timeline.duration)) long.")
                LazyVStack(spacing: 6) { ForEach(sentences) { row($0) } }
            }
        }
        .sheet(item: $preview) { PreviewSheet(request: $0) }
    }

    private func row(_ sentence: SpokenSentence) -> some View {
        let isIn = sentence.isInCut
        return HStack(spacing: 4) {
            Button { toggle(sentence) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sentence.text).trimType(.body).strikethrough(!isIn).foregroundStyle(isIn ? Palette.text : Palette.dim)
                    if !isIn { Label(sentence.isReplaced ? "Replaced by your new hook. Tap to bring it back" : sentence.isOtherTake ? "Another take. Tap to use it" : "Cut. Tap to bring it back", systemImage: "arrow.uturn.backward").trimType(.small).foregroundStyle(Palette.action) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel(sentence.text).accessibilityValue(isIn ? "In the cut" : sentence.isReplaced ? "Replaced by your new hook" : sentence.isOtherTake ? "Another take" : "Cut")
            .accessibilityHint(isIn ? "Cuts this sentence" : "Brings it back").accessibilityIdentifier("sentence-\(sentence.id)")
            CircleButton(symbol: "play.fill", label: "Play this sentence", look: .plain, size: 34) {
                guard let asset = editor.material.segment(sentence.segmentID).flatMap({ editor.material.asset($0.assetID) }) else { return }
                preview = PreviewRequest(title: "From the original", clips: [(editor.app.original(asset), sentence.range)], shape: editor.state.shape)
            }
            .foregroundStyle(Palette.dim)
        }
        .padding(.leading, 14).padding(.trailing, 2).padding(.vertical, 5)
        .background(isIn ? Palette.card : Palette.soft.opacity(0.6), in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func toggle(_ sentence: SpokenSentence) {
        if sentence.isInCut {
            editor.apply(editor.state.cutting(sentence, in: editor.material), "Cut a sentence", feedback: .cut)
        } else {
            editor.apply(editor.state.restoring(sentence, in: editor.material), sentence.isOtherTake ? "Switched takes" : "Brought back a sentence", feedback: .cut)
        }
    }
}
