import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// Talk over the video while it plays in silence.
struct VoiceoverSheet: View {
    let editor: EditorModel
    @State private var player = CutPlayer(isMuted: true)
    @State private var voice = Voiceover()
    @State private var start = 0.0
    @State private var problem: String?
    @State private var isTidying = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let isRecording = voice.phase == .recording
        SheetPage(title: "Voiceover", isBusy: isRecording || voice.phase == .finishing || isTidying) {
            ZStack {
                Palette.surround
                PlayerSurface(player: player.player)
            }
            .aspectRatio(editor.state.shape.ratio ?? player.ratio ?? 9 / 16, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) { TimeBadge(seconds: player.time).padding(9) }
            .clipShape(.rect(cornerRadius: 18, style: .continuous)).frame(height: 300).frame(maxWidth: .infinity).accessibilityHidden(true)
            if voice.phase == .refused {
                Notice(text: "TrimAI can’t hear you. Allow the microphone in Settings.").padding(.top, 12)
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.soft).padding(.top, 10)
            } else {
                Text(isTidying ? "Pip is cutting the long pauses…" : isRecording ? "Recording. Your video plays without its sound." : "Your voice starts at \(TimeText.clock(start)). The video stays silent while you talk.")
                    .trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 10)
                if let problem { Notice(text: problem).padding(.top, 10) }
                if voice.hasUnsaved, voice.phase == .ready, !isTidying {
                    Button("Save my recording") { problem = nil; Task { await keep() } }.buttonStyle(.soft).padding(.top, 10)
                }
                Button {
                    if isRecording { Task { await finish() } } else { problem = nil; Task { await voice.record(over: player, from: start) } }
                } label: {
                    RoundedRectangle(cornerRadius: isRecording ? 7 : 26, style: .continuous).fill(Color(hex: 0xFF443B))
                        .frame(width: isRecording ? 26 : 52, height: isRecording ? 26 : 52).frame(width: 70, height: 70)
                        .overlay { Circle().strokeBorder(Palette.text, lineWidth: 4) }
                        .animation(.easeOut(duration: 0.22), value: isRecording)
                }
                .buttonStyle(.press).disabled(!player.isReady || voice.phase == .starting || voice.phase == .finishing || isTidying)
                .frame(maxWidth: .infinity).padding(.top, 14)
                .accessibilityLabel(isRecording ? "Stop recording" : "Start recording").accessibilityIdentifier("record-voice")
            }
        }
        .onAppear {
            start = editor.player.time >= editor.timeline.duration.seconds - 0.5 ? 0 : editor.player.time
            player.load(editor.plan(for: editor.state), at: start)
        }
        .onChange(of: player.time) {
            voice.pictureMoved(to: player.time)
            if isRecording, player.time >= player.duration - 0.05 { Task { await finish() } }
        }
        .onChange(of: voice.phase) { if voice.phase == .failed { problem = "The microphone couldn’t start. Close other apps that use it and try again." } }
        // A call, Siri or leaving the app stops the microphone. What was said until then is kept, once the app is back on screen.
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            halt()
        }
        .onChange(of: scenePhase) { if scenePhase == .background { halt() } else { finishHalted() } }
        .onDisappear { player.pause(); voice.cancel() }
    }

    private func halt() {
        guard voice.phase == .recording else { return }
        player.pause()
        voice.halt()
        finishHalted()
    }

    private func finishHalted() {
        if voice.isHalted, voice.phase == .recording, scenePhase == .active { Task { await finish() } }
    }

    private func finish() async {
        player.pause()
        guard voice.phase == .recording else { return }
        voice.stop()
        await keep()
    }

    private func keep() async {
        editor.app.startAdding()
        defer { editor.app.doneAdding() }
        let made: (file: Insert.File, from: MediaTime)
        do { made = try await voice.keep(in: editor.app.storage.originals) } catch {
            problem = switch error as? ImportError {
            case .tooShort: "That was too short to keep. Try again."
            case .noSpace: "Your iPhone is out of storage. Free some space, then save your recording."
            default: "Your recording couldn’t be saved yet. Try once more."
            }
            return
        }
        guard let all = made.file.duration else { return }
        let sound = AddedSound(title: "Voiceover", kind: .voiceover, file: made.file, from: made.from, at: editor.soundPoint(at: start), length: all - made.from)
        let wasHalted = voice.isHalted
        // Pip listens on the phone, leaves out long pauses and retakes and, for footage with nobody talking, fits the clips to the voice.
        isTidying = true
        let cut = await editor.app.voiceoverCut(editor.app.inserted(made.file), recording: MediaRange(start: made.from, end: all),
                                                language: editor.project.language, pace: editor.state.pace)
        isTidying = false
        var laid: VoiceoverFit.Result?
        if let cut {
            laid = VoiceoverFit.lay(cut, as: sound, start: MediaTime(rounding: start), fitsPicture: editor.state.isQuiet(in: editor.material),
                                    state: editor.state, material: editor.material)
        }
        let isTidied = laid.map { editor.apply($0.operations, $0.clipsFitted > 0 ? "Recorded a voiceover and fitted the clips" : "Recorded a voiceover") } ?? false
        if !isTidied {
            laid = nil
            guard editor.apply([.setAddedSound(sound)], "Recorded a voiceover") else { return }
        }
        voice.cancel()
        editor.sheet = nil
        editor.player.scrub(to: start)
        editor.hold(.sound(sound.id))
        editor.app.say(Self.message(laid, wasHalted: wasHalted))
    }

    private static func message(_ laid: VoiceoverFit.Result?, wasHalted: Bool) -> String {
        if wasHalted { return "Recording stopped early. What you said before that is in." }
        guard let laid else { return "Your voiceover is in. Tap play to hear it." }
        if laid.runsLonger { return "Your voiceover is in, but it’s longer than the video, so the end won’t be heard." }
        return laid.clipsFitted > 0 ? "Your voiceover is in. Pip cut the long pauses and changes clips as each sentence ends."
            : "Your voiceover is in. Pip cut the long pauses."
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
