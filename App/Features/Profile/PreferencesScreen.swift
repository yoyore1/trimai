import SwiftUI
import TrimCore
import TrimMedia

struct PreferencesScreen: View {
    @Environment(AppModel.self) private var app
    @State private var canRead = true

    var body: some View {
        @Bindable var preferences = app.preferences
        Page("Preferences") {
            heading("Look and feel")
            Segments(options: [(.system, "Automatic"), (.light, "Light"), (.dark, "Dark")], selection: $preferences.appearance)
                .padding(.bottom, 12)
            ListBox {
                ToggleRow("Motion", detail: "Screen and sheet transitions", token: Token("sparkles"), isOn: $preferences.hasMotion)
                ToggleRow("Haptic feedback", detail: "On supported devices", token: Token("iphone.radiowaves.left.and.right"), isOn: $preferences.hasTouch)
            }

            heading("New videos start with")
            Segments(options: [(.relaxed, "Relaxed"), (.natural, "Natural"), (.tight, "Tight")], selection: $preferences.style.pace)
            Text("How much of each pause stays in.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 7).padding(.bottom, 12)
            Segments(options: [(.vertical, "9:16"), (.wide, "16:9"), (.portrait, "4:5"), (.square, "1:1"), (.original, "As filmed")], selection: $preferences.style.shape)
            Text(ShapeSheet.about(preferences.style.shape)).trimType(.small).foregroundStyle(Palette.dim).padding(.top, 7).padding(.bottom, 12)
            ListBox {
                ToggleRow("Captions", detail: "You can change this for each video", token: Token("captions.bubble.fill"), isOn: $preferences.style.captionsOn)
            }

            #if DEBUG
            if OnlinePicker.key != nil {
                heading("Test build")
                OnlinePickerRow()
            }
            #endif

            heading("Camera")
            ListBox {
                ToggleRow("Mirror the front camera", detail: "Saves selfies the way you see them", token: Token("arrow.left.and.right.righttriangle.left.righttriangle.right"), isOn: $preferences.mirrorsFrontCamera)
                ToggleRow("Countdown", detail: "Three seconds before filming starts", token: Token("timer"), isOn: $preferences.hasCountdown)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Script size").trimType(.bodyBold).foregroundStyle(Palette.text)
                    TrackSlider("Script size", value: $preferences.scriptSize, in: 16...37, step: 3)
                    Text("I stopped buying coffee out.").trimType(.section, size: preferences.scriptSize).foregroundStyle(Palette.brightMint)
                        .frame(maxWidth: .infinity, minHeight: 54).padding(10)
                        .background(Color(hex: 0x191619), in: .rect(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
                }
                .padding(.vertical, 14).rowLine()
            }

            heading("Language")
            ListBox {
                LanguageRow(title: "What you speak", detail: "Words are read on your iPhone", automatic: "Same as iPhone", selection: $preferences.language)
            }
            if !canRead {
                Notice(text: "Your iPhone can’t read words in this language by itself yet, so Pip can only cut long silences.").padding(.top, 10)
            }
        }
        .task(id: preferences.language) { canRead = await DeviceListener.canRead(preferences.locale) }
    }

    private func heading(_ text: String) -> some View {
        Text(text).trimType(.action).foregroundStyle(Palette.text).padding(.top, 20).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
    }
}

/// Picks a language the phone can read by itself.
struct LanguageRow: View {
    let title: String
    let detail: String
    /// What no choice at all is called.
    let automatic: String
    @Binding var selection: String?
    @State private var languages: [Locale] = []

    var body: some View {
        HStack {
            RowLabel(token: Token("waveform"), title: title, detail: detail) { EmptyView() }
            Menu {
                Picker(title, selection: $selection) {
                    Text(automatic).tag(String?.none)
                    ForEach(languages, id: \.identifier) { Text(Self.name($0)).tag(Optional($0.identifier)) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(selection.map { Self.name(Locale(identifier: $0)) } ?? automatic).trimType(.bodyBold, size: 15).lineLimit(2).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Palette.action).frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            }
            .layoutPriority(1).accessibilityLabel(title).accessibilityValue(selection.map { Self.name(Locale(identifier: $0)) } ?? automatic)
        }
        .rowLine()
        .task { languages = await Task.detached { await DeviceListener.languages() }.value }
    }

    static func name(_ locale: Locale) -> String { Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier }
}

// MARK: Storage

struct StorageScreen: View {
    private struct Recording: Identifiable {
        let url: URL
        let date: Date
        let size: Int64
        /// Nil when the file can't be opened.
        let info: ClipInfo?
        var id: URL { url }
    }

    @Environment(AppModel.self) private var app
    @State private var recordings: [Recording]?
    @State private var sizes: (footage: Int64, saved: Int64, temporary: Int64)?
    @State private var erasing: Recording?
    @State private var playing: PreviewRequest?
    @State private var isWorking = false

    var body: some View {
        Page("Storage") {
            if let recordings, !recordings.isEmpty {
                SectionTitle("Recordings you haven’t used")
                ListBox { ForEach(recordings) { row($0) } }
                Text("Takes stay here until you use or erase them.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 8)
            }
            SectionTitle("On this iPhone")
            ListBox {
                amount("Your footage", "Untouched copies of what you imported or filmed", sizes?.footage)
                amount("Saved videos", "Finished versions you can share again", sizes?.saved)
                HStack {
                    amount("Temporary files", "Safe to clear. No video is lost", sizes?.temporary)
                    if (sizes?.temporary ?? 0) > 0 {
                        Button("Clear", action: clearTemporary).buttonStyle(.textLink).disabled(app.importing != nil || app.queue.jobs.contains(where: \.isRunning))
                    }
                }
            }
            if !app.deleted.isEmpty {
                ListBox {
                    ActionRow("Recently deleted", detail: "Erase projects for good, or bring them back", token: Token("trash")) { app.path.append(.deleted) }
                }
                .padding(.top, 12)
            }
            Text("To free up space, delete a project and then erase it from Recently deleted. Your footage goes with it unless another project uses it.")
                .trimType(.small).foregroundStyle(Palette.dim).padding(.top, 12)
        }
        .task { await refresh() }
        .sheet(item: $playing) { PreviewSheet(request: $0) }
        .confirmationDialog("Erase this recording?", isPresented: Binding { erasing != nil } set: { if !$0 { erasing = nil } },
                            titleVisibility: .visible, presenting: erasing) { recording in
            Button("Erase recording", role: .destructive) {
                try? FileManager.default.removeItem(at: recording.url)
                Task { await refresh() }
            }
        } message: { _ in Text("This is the only copy TrimAI has. It can’t be undone.") }
    }

    private func amount(_ title: String, _ detail: String, _ bytes: Int64?) -> some View {
        RowLabel(token: nil, title: title, detail: detail) {
            if let bytes { Text(bytes.formatted(.byteCount(style: .file, spellsOutZero: false))).trimType(.small).foregroundStyle(Palette.dim).monospacedDigit() }
        }
        .rowLine()
    }

    private func row(_ recording: Recording) -> some View {
        HStack(spacing: 13) {
            Button {
                guard let info = recording.info else { return }
                playing = PreviewRequest(title: "Recording", clips: [(recording.url, MediaRange(start: .zero, end: info.duration))], shape: info.naturalShape)
            } label: {
                FrameImage(url: recording.url, time: .milliseconds(300), height: 66).frame(width: 48, height: 62)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.press).accessibilityLabel("Play recording")
            VStack(alignment: .leading, spacing: 3) {
                Text(recording.date.formatted(date: .abbreviated, time: .shortened)).trimType(.bodyBold).foregroundStyle(Palette.text)
                Text(recording.info.map { "\(TimeText.clock($0.duration)) · \(recording.size.formatted(.byteCount(style: .file)))" } ?? "This one can’t be opened")
                    .trimType(.small).foregroundStyle(Palette.dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if recording.info != nil { Button("Use") { use(recording) }.buttonStyle(.textLink).disabled(isWorking) }
            Button("Erase recording", systemImage: "trash") { erasing = recording }
                .labelStyle(.iconOnly).foregroundStyle(Palette.critical).frame(minWidth: 44, minHeight: 44)
        }
        .padding(.vertical, 8).rowLine()
    }

    private func use(_ recording: Recording) {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await app.addToDraft(recording.url, origin: .recorded)
                try? FileManager.default.removeItem(at: recording.url)
                app.path = [.review]
            } catch { app.say(AppModel.words(for: error)) }
        }
    }

    private func refresh() async {
        let storage = app.storage
        let found = await Task.detached { () -> [(URL, Date, Int64)] in
            let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey]
            let files = (try? FileManager.default.contentsOfDirectory(at: storage.recordings, includingPropertiesForKeys: keys)) ?? []
            return files.map { file in
                let values = try? file.resourceValues(forKeys: Set(keys))
                return (file, values?.creationDate ?? .distantPast, Int64(values?.fileSize ?? 0))
            }.sorted { $0.1 > $1.1 }
        }.value
        var next: [Recording] = []
        for (url, date, size) in found { next.append(Recording(url: url, date: date, size: size, info: try? await ClipImporter.inspect(url))) }
        recordings = next
        sizes = await Task.detached {
            (Storage.size(of: storage.originals), Storage.size(of: storage.exports), Storage.size(of: .temporaryDirectory))
        }.value
    }

    private func clearTemporary() {
        let files = (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files { try? FileManager.default.removeItem(at: file) }
        Task { await refresh() }
    }
}

// MARK: Help

struct HelpScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        Page("Help and privacy") {
            ListBox {
                if Sample.isAvailable {
                    ActionRow("Try the sample", detail: "A coffee ad, ready to edit", token: Token("cup.and.saucer.fill", tint: .butter)) { app.openSample() }
                }
                ActionRow("Watch the intro again", token: Token(image: "TrimPipFace", tint: .peach)) {
                    app.path = []
                    app.intro = OnboardingProgress()
                }
            }
            answer("How does Pip make a cut?", "Pip listens for pauses, false starts and lines you said again, and keeps the last good one. Quiet moments stay when something is happening in the picture. Every cut can be undone.")
            answer("What counts as a minute?", "A minute of new footage uses one minute of your plan. Editing, retrying, new versions and saving again don’t use any more, as long as it’s the same footage.")
            answer("What leaves my iPhone?", "Not your videos, your words, your scripts or your briefs. Listening and editing happen on your iPhone. The App Store handles payments and tells TrimAI only whether you have a plan.")
            answer("What does Scout check?", "Scout looks for the words your brief asks for in what you actually say. It can’t see what’s in the picture, so it asks you to check those yourself. The brand still has the final say.")
            answer("Can I cancel and keep my videos?", "Yes. Everything you’ve made stays in TrimAI and can still be edited, saved and shared.")
            PlanLinks().padding(.top, 14)
            Text("TrimAI \(version)").trimType(.small).foregroundStyle(Palette.dim).frame(maxWidth: .infinity).padding(.top, 8)
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func answer(_ question: String, _ answer: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(question).trimType(.bodyBold).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            Text(answer).trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
        }
        .padding(.top, 20)
    }
}
