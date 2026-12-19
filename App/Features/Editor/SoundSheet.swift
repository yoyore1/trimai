import SwiftUI
import TrimCore

/// How the voice sounds: one switch and one slider.
struct SoundSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var volume = 100.0

    var body: some View {
        let sound = editor.state.sound ?? .asFilmed
        SheetPage(title: "Sound") {
            if editor.material.assets.contains(where: \.hasAudio) {
                ListBox {
                    ToggleRow("Clean up the voice", detail: "Less background noise, and an even volume", token: Token("waveform", tint: .mint), isOn: Binding { sound.isClean } set: {
                        editor.apply([.setSound(SoundSettings(isClean: $0, volume: sound.volume))], $0 ? "Cleaned up the voice" : "Put the sound back", feedback: nil)
                    })
                }
                SliderRow(title: "Volume", says: volume == 0 ? "Muted" : "\(Int(volume))%", value: $volume, limits: 0...200, step: 10)
                Text(note).trimType(.small).foregroundStyle(Palette.dim).padding(.top, 4)
                Button("Hear it") { save(); dismiss(); editor.player.play() }.buttonStyle(.primary).padding(.top, 16)
            } else {
                Notice(text: "This video was filmed without sound.", tone: .calm)
            }
        }
        .onAppear { volume = Double(sound.volume) }
        // The slider moves through many values. Only the one it stops at becomes an edit.
        .task(id: volume) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear(perform: save)
    }

    private var note: String {
        editor.player.isLoading ? "Getting the sound ready…" : "Your recording stays as it was. You can switch this back at any time."
    }

    private func save() {
        var sound = editor.state.sound ?? .asFilmed
        guard sound.volume != Int(volume) else { return }
        sound.volume = Int(volume)
        editor.apply([.setSound(sound)], "Changed the volume", feedback: nil)
    }
}

struct SpeedSheet: View {
    let editor: EditorModel

    var body: some View {
        SheetPage(title: "Speed") {
            SheetCopy("Your video is \(TimeText.clock(editor.timeline.duration)) long. Voices keep their normal pitch.")
            ChoiceGrid(options: Speed.choices.map { ($0, SpeedText.times($0)) },
                       selection: Binding { editor.state.speed ?? 100 } set: { editor.apply([.setSpeed($0)], "Changed the speed", feedback: nil) })
            Text("This sets the whole video. To change one part, tap it on the strip.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 12)
        }
    }
}

enum SpeedText {
    /// "1.25×", or "Normal".
    static func times(_ percent: Int) -> String {
        percent == 100 ? "Normal" : "\((Double(percent) / 100).formatted(.number.precision(.fractionLength(0...2))))×"
    }
}
