import SwiftUI
import TrimCore

/// Cue's script: paste it, read it back, rehearse it. It goes with the next video and nothing after that.
struct ScriptScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isWriting: Bool

    var body: some View {
        Page(title: "Teleprompter") {
            HStack(spacing: 14) {
                Image("TrimCue").resizable().scaledToFit().frame(width: 72, height: 72).accessibilityHidden(true)
                Text("Cue keeps your next line by the lens and follows your voice while you film.").trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
            }
            .padding(.bottom, 14)
            TextEditor(text: $text).trimType(.body, size: 18).focused($isWriting).scrollContentBackground(.hidden)
                .padding(12).frame(minHeight: 240)
                .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste or write your script. One thought per line reads best.").trimType(.body, size: 18)
                            .foregroundStyle(Palette.dim).padding(.horizontal, 17).padding(.vertical, 20).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Script")
            HStack {
                Text(lines.isEmpty ? "Nothing here yet" : "\(TimeText.count(lines.count, "line")) · about \(TimeText.clock(seconds)) to say").trimType(.small).foregroundStyle(Palette.dim)
                Spacer()
                if !text.isEmpty { Button("Clear") { text = "" }.buttonStyle(.textLink) }
            }
            .padding(.top, 6)
        } footer: {
            HStack(spacing: 10) {
                Button("Rehearse") { keep(); app.camera = .rehearsal }.buttonStyle(.soft).disabled(lines.isEmpty)
                Button("Record") { keep(); app.camera = .newVideo }.buttonStyle(.primary).disabled(lines.isEmpty)
            }
            .padding(.top, 8)
        }
        .onAppear { text = app.draft.script ?? "" }
        .onDisappear(perform: keep)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isWriting = false } } }
    }

    private var lines: [String] { ScriptFollower.lines(of: text) }
    /// About 150 words a minute, which is an easy speaking pace.
    private var seconds: Double { Double(text.split(whereSeparator: \.isWhitespace).count) / 2.5 }

    private func keep() {
        let script = lines.isEmpty ? nil : text
        if app.draft.script != script { app.draft.script = script }
    }
}
