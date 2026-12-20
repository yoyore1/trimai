import CoreTransferable
import PhotosUI
import SwiftUI
import TrimCore

/// A video lent by Photos. It takes the file back straight away, so the app makes its own copy first.
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

extension View {
    /// Opens the photo library for videos only. The app never asks to see the whole library.
    func videoPicker(isPresented: Binding<Bool>, limit: Int = 20, _ picked: @escaping ([PhotosPickerItem]) -> Void) -> some View {
        modifier(VideoPicker(isPresented: isPresented, limit: limit, picked: picked))
    }
}

private struct VideoPicker: ViewModifier {
    @Binding var isPresented: Bool
    let limit: Int
    let picked: ([PhotosPickerItem]) -> Void
    @State private var items: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $items, maxSelectionCount: limit, selectionBehavior: .ordered,
                          matching: .videos, preferredItemEncoding: .current)
            .onChange(of: items) {
                guard !items.isEmpty else { return }
                picked(items)
                items = []
            }
    }
}

extension AppModel {
    /// Copies the chosen videos in and opens the review screen when at least one made it.
    func importVideos(_ items: [PhotosPickerItem]) async -> String? {
        let result = await addToDraft(count: items.count) { index in
            guard let video = try await items[index].loadTransferable(type: PickedVideo.self) else { throw CocoaError(.fileReadUnknown) }
            return video.url
        }
        if result.added > 0, path.last != .review { leaveSheet { self.path = [.review] } }
        return result.problem
    }
}

struct CreateSheet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SheetPage(title: "Create") {
            CreateTiles()
            ListBox {
                ActionRow("Teleprompter", detail: app.draft.script == nil ? "Rehearse your script" : "Your script is ready", token: Token(image: "TrimCue", tint: .mint)) {
                    app.leaveSheet { app.path.append(.script) }
                }
                if filmsForBrands {
                    ActionRow("Filming for a brand?", detail: app.draft.brief.map { "\(TimeText.count($0.requirements.count, "check")) ready" } ?? "Paste what they asked you to say",
                              token: Token(image: "TrimScout", tint: .lilac)) {
                        app.leaveSheet { app.path.append(.brief) }
                    }
                }
                if !app.draft.clips.isEmpty {
                    ActionRow("Carry on where you stopped", detail: TimeText.count(app.draft.clips.count, "clip") + " waiting", token: Token("film.stack", tint: .peach)) {
                        app.leaveSheet { app.path = [.review] }
                    }
                }
                if recordings > 0 {
                    ActionRow("Recordings you haven’t used", detail: TimeText.count(recordings, "take"), token: Token("video.fill")) {
                        app.leaveSheet { app.path.append(.storage) }
                    }
                }
            }
            .padding(.top, 12)
        }
    }

    /// Somebody who said they film something else isn't asked. They can still add a brief with their clips.
    private var filmsForBrands: Bool { app.draft.brief != nil || [nil, .ugc, .mix].contains(app.preferences.film) }

    /// Takes survive a closed camera or a crash, so there has to be a way back to them.
    private var recordings: Int { (try? FileManager.default.contentsOfDirectory(atPath: app.storage.recordings.path).count) ?? 0 }
}

/// The two ways to start, side by side.
struct CreateTiles: View {
    @Environment(AppModel.self) private var app
    @State private var isPicking = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { tiles }
                VStack(spacing: 12) { tiles }
            }
            if let importing = app.importing {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(importing.total == 1 ? "Bringing in your video…" : "Bringing in video \(min(importing.done + 1, importing.total)) of \(importing.total)…")
                        .trimType(.small).foregroundStyle(Palette.dim)
                    Spacer()
                }
            }
            if let problem { Notice(text: problem) }
        }
        .videoPicker(isPresented: $isPicking) { items in Task { problem = await app.importVideos(items) } }
        .disabled(app.importing != nil)
    }

    @ViewBuilder private var tiles: some View {
        tile("Choose videos", "From library", "photo.on.rectangle", isMain: true) { isPicking = true }
            .accessibilityIdentifier("choose-videos")
        tile("Record", "With camera", "camera", isMain: false) { app.leaveSheet { app.camera = .newVideo } }
            .accessibilityIdentifier("record")
    }

    private func tile(_ title: String, _ detail: String, _ symbol: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Token(symbol, tint: isMain ? .light : .mint)
                Spacer(minLength: 14)
                Text(title).trimType(.action)
                Text(detail).trimType(.small).foregroundStyle(isMain ? Palette.ink : Palette.dim)
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isMain ? Palette.onApricot : Palette.text)
            .frame(maxWidth: .infinity, minHeight: 103, alignment: .leading)
            .padding(19)
            .background(isMain ? Palette.apricot : Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.press)
    }
}
