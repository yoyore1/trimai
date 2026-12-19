import SwiftUI
import TrimCore

struct ProjectsScreen: View {
    enum Filter: Hashable { case all, drafts, saved }

    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var filter: Filter

    init(filter: Filter = .all) { _filter = State(initialValue: filter) }

    var body: some View {
        Page("Projects") {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.dim).accessibilityHidden(true)
                TextField("Search by name or words", text: $search).trimType(.body).submitLabel(.search).autocorrectionDisabled()
                if !search.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).foregroundStyle(Palette.dim)
                }
            }
            .padding(.horizontal, 15).frame(minHeight: 50)
            .background(Palette.card, in: .rect(cornerRadius: 16, style: .continuous))
            .padding(.bottom, 12)
            Segments(options: [(.all, "All"), (.drafts, "Drafts"), (.saved, "Saved")], selection: $filter)
                .padding(.bottom, 14)

            if !app.queue.jobs.isEmpty, filter != .saved, search.isEmpty {
                ListBox { ForEach(app.queue.jobs) { JobRow(job: $0) } }.padding(.bottom, 14)
            }
            if results.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nothing here yet" : "No matches", systemImage: "film",
                                       description: Text(search.isEmpty ? "Your projects show up here." : "Try another word from the title or the video."))
                    .padding(.top, 30)
            } else {
                ListBox { ForEach(results, id: \.id) { ProjectRow(project: $0) } }
            }
            if !app.unreadable.isEmpty {
                Notice(text: "\(TimeText.count(app.unreadable.count, "project")) can’t be opened by this version of TrimAI. Nothing has been deleted.")
                    .padding(.top, 14)
            }
            if !app.deleted.isEmpty {
                Button("Recently deleted (\(app.deleted.count))") { app.path.append(.deleted) }.buttonStyle(.textLink).padding(.top, 10)
            }
        }
    }

    private var results: [ProjectDocument] {
        app.projects.filter { project in
            switch filter {
            case .all: true
            case .drafts: !project.isCurrentRevisionSaved
            case .saved: !project.exports.isEmpty
            }
        }.filter { project in
            guard !search.isEmpty else { return true }
            return project.title.localizedStandardContains(search)
                || project.material.segments.contains { $0.transcript.localizedStandardContains(search) }
        }
    }
}

private struct ProjectRow: View {
    let project: ProjectDocument
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.path.append(.editor(project.id)) } label: {
            HStack(spacing: 13) {
                FrameImage(url: project.coverFrame.map { app.original($0.0) }, time: project.coverFrame?.1 ?? .zero, height: 72)
                    .frame(width: 52, height: 66).clipShape(.rect(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.title).trimType(.bodyBold).foregroundStyle(Palette.text)
                    Text(project.metaText).trimType(.small).foregroundStyle(Palette.dim)
                    if !project.exports.isEmpty {
                        Text(TimeText.count(project.exports.count, "saved video")).trimType(.small).foregroundStyle(Palette.onMint)
                    }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.dim)
            }
            .padding(.vertical, 9).contentShape(Rectangle())
        }
        .buttonStyle(.press).projectMenu(project).rowLine()
    }
}

struct DeletedScreen: View {
    @Environment(AppModel.self) private var app
    @State private var erasing: ProjectDocument?

    var body: some View {
        Page("Recently deleted") {
            if app.deleted.isEmpty {
                ContentUnavailableView("Nothing deleted", systemImage: "trash").padding(.top, 60)
            } else {
                SheetCopy("These stay here until you erase them.")
                ListBox {
                    ForEach(app.deleted, id: \.id) { project in
                        RowLabel(token: nil, title: project.title, detail: TimeText.clock(project.timeline.duration)) {
                            Button("Restore") { app.restore(project.id) }.buttonStyle(.textLink)
                            Button("Erase “\(project.title)”", systemImage: "trash") { erasing = project }
                                .labelStyle(.iconOnly).foregroundStyle(Palette.critical).frame(minWidth: 44, minHeight: 44)
                        }
                        .rowLine()
                    }
                }
            }
        }
        .confirmationDialog("Erase this project?", isPresented: Binding { erasing != nil } set: { if !$0 { erasing = nil } },
                            titleVisibility: .visible, presenting: erasing) { project in
            Button("Erase “\(project.title)”", role: .destructive) { app.deleteForever(project.id) }
        } message: { _ in
            Text("This also erases its saved videos, and its footage if no other project uses it. It can’t be undone. Copies in Photos or Files stay where they are.")
        }
    }
}

/// Every file saved from one project, including from versions that have changed since.
struct VersionsSheet: View {
    let id: ProjectID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var sharing: URL?

    var body: some View {
        SheetPage(title: "Saved versions") {
            if let project = app.project(id) {
                if project.exports.isEmpty { SheetCopy("Videos you save from this project show up here.") }
                ListBox {
                    ForEach(project.exports.reversed(), id: \.id) { export in
                        let file = app.storage.export(export, of: id)
                        let isThere = FileManager.default.fileExists(atPath: file.path)
                        RowLabel(token: Token("film", tint: .mint), title: export.fileName,
                                 detail: isThere ? "\(TimeText.clock(export.duration)) · \(export.date.formatted(date: .abbreviated, time: .shortened))"
                                                 : "This file was removed from your iPhone") {
                            if isThere {
                                Button("Share \(export.fileName)", systemImage: "square.and.arrow.up") { sharing = file }
                                    .labelStyle(.iconOnly).foregroundStyle(Palette.action).frame(minWidth: 44, minHeight: 44)
                            }
                        }
                        .rowLine()
                    }
                }
                if project.versions.count > 1 {
                    SectionTitle("Open a version")
                    ListBox {
                        ForEach(project.versions, id: \.id) { version in
                            ActionRow("Version \(version.number)", detail: version.id == project.currentVersionID ? "Open now" : version.current.summary) {
                                var project = project
                                guard (try? project.open(version.id)) != nil, app.save(project) else { return }
                                dismiss()
                                app.open(id)
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $sharing) { ShareSheet(url: $0) { _ in } }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }
