import AVFoundation
import PhotosUI
import SwiftUI
import TrimCore
import TrimMedia
import UniformTypeIdentifiers

/// How the voice sounds, and everything that's heard along with it.
struct SoundSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var volume = 100.0
    @State private var isFinding = false
    @State private var picked: PhotosPickerItem?
    @State private var isAdding = false
    @State private var problem: String?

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
            } else {
                Notice(text: "This video was filmed without sound.", tone: .calm)
            }
            SectionTitle("Add a sound")
            if let problem { Notice(text: problem).padding(.bottom, 10) }
            ListBox {
                ActionRow("Record a voiceover", detail: "Talk while your video plays", token: Token("mic.fill", tint: .peach)) { editor.sheet = .voiceover }
                    .accessibilityIdentifier("add-voiceover")
                ActionRow("Add a sound file", detail: "Music or anything else in your Files", token: Token("music.note", tint: .lilac)) { isFinding = true }
                    .accessibilityIdentifier("add-sound-file")
                PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) {
                    RowLabel(token: Token("film", tint: .butter), title: "Use the sound of a video", detail: "Only its sound, from your Photos") {
                        if isAdding { ProgressView() } else { Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.dim) }
                    }
                }
                .buttonStyle(.press).rowLine().accessibilityIdentifier("add-video-sound")
            }
            .disabled(isAdding)
            added
            Button("Hear it") { save(); dismiss(); editor.player.play() }.buttonStyle(.primary).padding(.top, 16)
        }
        .onAppear { volume = Double(sound.volume) }
        // The slider moves through many values. Only the one it stops at becomes an edit.
        .task(id: volume) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear(perform: save)
        .fileImporter(isPresented: $isFinding, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            add(title: url.deletingPathExtension().lastPathComponent) {
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                return try await SoundImporter.keep(url, in: editor.app.storage.originals)
            }
        }
        .onChange(of: picked) {
            guard let item = picked else { return }
            add(title: "Sound of a video") {
                guard let video = try await item.loadTransferable(type: PickedVideo.self) else { throw ImportError.unreadable }
                defer { try? FileManager.default.removeItem(at: video.url) }
                return try await SoundImporter.keep(video.url, in: editor.app.storage.originals)
            }
        }
    }

    @ViewBuilder private var added: some View {
        if let sounds = editor.state.sounds {
            let placed = editor.state.placedSounds(in: editor.material)
            ListBox {
                ForEach(sounds) { sound in
                    let range = placed.first { $0.item.id == sound.id }?.range
                    ActionRow(sound.title, detail: range.map { "\(TimeText.clock($0.start)) to \(TimeText.clock($0.end))" } ?? "Not heard, because its part was cut",
                              token: Token(sound.kind == .voiceover ? "mic.fill" : "music.note", tint: .mint)) { editor.sheet = .oneSound(sound.id) }
                }
            }
            .padding(.top, 12)
        }
    }

    private func add(title: String, _ load: @escaping () async throws -> Insert.File) {
        (isAdding, problem) = (true, nil)
        let start = editor.player.time
        editor.app.startAdding()
        Task {
            defer { (isAdding, picked) = (false, nil); editor.app.doneAdding() }
            do {
                let file = try await load()
                guard let length = file.duration else { return }
                let sound = AddedSound(title: title, kind: .file, file: file, at: editor.soundPoint(at: start), length: length)
                if editor.apply([.setAddedSound(sound)], "Added a sound") { editor.sheet = .oneSound(sound.id) }
            } catch {
                problem = switch error as? ImportError {
                case .copyProtected: "That sound is copy-protected, so it can’t be used."
                case .noSpace: "Your iPhone is out of storage. Free some space and try again."
                case .tooShort: "That sound is too short to use."
                case .missing, .unreadable, nil: "No sound could be read from that. Try another one."
                }
            }
        }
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

/// One added sound: when it starts, how long it lasts and how loud it is.
struct AddedSoundSheet: View {
    let editor: EditorModel
    let id: SoundID
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AddedSound?
    @State private var start = 0.0
    /// Where the slider was before anybody touched it.
    @State private var settled = 0.0

    var body: some View {
        SheetPage(title: draft?.title ?? "Sound") {
            if let sound = draft {
                let whole = editor.timeline.duration.seconds
                let all = sound.file.duration?.seconds ?? 0
                SliderRow(title: "Volume", says: sound.volume == 0 ? "Muted" : "\(sound.volume)%", value: part(\.volume), limits: 0...100, step: 5)
                if sound.kind == .file {
                    Text("It gets quieter by itself while someone talks.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 2)
                }
                if whole > 1 { SliderRow(title: "Starts at", says: TimeText.clock(start), value: $start, limits: 0...max(whole - 0.5, 0.5), step: 0.5) }
                if all > 1 {
                    SliderRow(title: "Stays for", says: TimeText.clock(sound.length), value: Binding { sound.length.seconds } set: { seconds in
                        draft?.length = min(MediaTime(rounding: seconds), (sound.file.duration ?? .zero) - sound.from)
                    }, limits: 0.5...max(all - sound.from.seconds, 1), step: 0.5)
                    SliderRow(title: "Start inside the sound", says: TimeText.clock(sound.from), value: Binding { sound.from.seconds } set: { seconds in
                        let from = min(MediaTime(rounding: seconds), (sound.file.duration ?? .zero) - .milliseconds(500))
                        draft?.from = from
                        draft?.length = min(sound.length, (sound.file.duration ?? .zero) - from)
                    }, limits: 0...max(all - 0.5, 0.5), step: 0.5)
                }
                Button("Hear it") { save(); dismiss(); editor.player.scrub(to: max(0, start - 0.5)); editor.player.play() }.buttonStyle(.primary).padding(.top, 16)
                    .accessibilityIdentifier("hear-sound")
                Button("Remove") { draft = nil; if editor.apply([.removeAddedSound(id)], "Removed a sound") { dismiss() } }.buttonStyle(.soft).padding(.top, 10)
            }
        }
        .onAppear {
            draft = editor.state.sounds?.first { $0.id == id }
            start = editor.state.placedSounds(in: editor.material).first { $0.item.id == id }?.range.start.seconds ?? 0
            settled = start
        }
        .onDisappear(perform: save)
    }

    private func part(_ path: WritableKeyPath<AddedSound, Int>) -> Binding<Double> {
        Binding { Double(draft?[keyPath: path] ?? 0) } set: { draft?[keyPath: path] = Int($0) }
    }

    private func save() {
        guard var sound = draft, let old = editor.state.sounds?.first(where: { $0.id == id }) else { return }
        // Only looking at a sound never moves it, even when the part it belongs to was cut.
        if abs(settled - start) > 0.05 { (sound.at, settled) = (editor.soundPoint(at: start), start) }
        if sound != old { editor.apply([.setAddedSound(sound)], "Changed a sound", feedback: nil) }
    }
}

/// Talk over the video while it plays in silence.
struct VoiceoverSheet: View {
    let editor: EditorModel
    @State private var player = CutPlayer(isMuted: true)
    @State private var voice = Voiceover()
    @State private var start = 0.0
    @State private var problem: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let isRecording = voice.phase == .recording
        SheetPage(title: "Voiceover", isBusy: isRecording || voice.phase == .finishing) {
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
                Text(isRecording ? "Recording. Your video plays without its sound." : "Your voice starts at \(TimeText.clock(start)). The video stays silent while you talk.")
                    .trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 10)
                if let problem { Notice(text: problem).padding(.top, 10) }
                if voice.hasUnsaved, voice.phase == .ready {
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
                .buttonStyle(.press).disabled(!player.isReady || voice.phase == .starting || voice.phase == .finishing)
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
        guard editor.apply([.setAddedSound(sound)], "Recorded a voiceover") else { return }
        voice.cancel()
        editor.sheet = nil
        editor.player.scrub(to: start)
        editor.app.say(wasHalted ? "Recording stopped early. What you said before that is in." : "Your voiceover is in. Tap play to hear it.")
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
