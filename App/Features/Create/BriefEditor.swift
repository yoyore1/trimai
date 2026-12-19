import PDFKit
import SwiftUI
import TrimCore
import UniformTypeIdentifiers

/// Scout's brief for the next video.
struct DraftBriefScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Page("Brand brief") { BriefEditor(brief: $app.draft.brief) }
    }
}

/// Paste a brief, check what Scout understood, and correct it. Nothing is checked until the creator has seen the list.
struct BriefEditor: View {
    @Binding var brief: Brief?
    @State private var text = ""
    @State private var isImporting = false
    @State private var problem: String?
    @State private var editing: Requirement?
    @FocusState private var isWriting: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image("TrimScout").resizable().scaledToFit().frame(width: 72, height: 72).accessibilityHidden(true)
                Text(brief == nil ? "Paste what the brand sent. Scout turns it into checks you can correct." : "Scout checks these against every version of your cut.")
                    .trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
            }
            .padding(.bottom, 14)
            if let brief { list(brief) } else { paste }
            if let problem { Notice(text: problem).padding(.top, 12) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .plainText, .rtf]) { result in
            guard case .success(let url) = result else { return }
            if let found = Self.text(in: url) { text = found; problem = nil } else { problem = "That document has no text Scout can read." }
        }
        .sheet(item: $editing) { requirement in
            RequirementSheet(requirement: requirement) { changed in
                var next = brief ?? Brief(requirements: [])
                if let index = next.requirements.firstIndex(where: { $0.id == requirement.id }) {
                    if let changed { next.requirements[index] = changed } else { next.requirements.remove(at: index) }
                } else if let changed { next.requirements.append(changed) }
                brief = next.requirements.isEmpty ? nil : next
            }
        }
    }

    private var paste: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $text).trimType(.body).focused($isWriting).scrollContentBackground(.hidden)
                .padding(12).frame(minHeight: 170)
                .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("For example: Say “Use code BEAN15”. Keep it under 30 seconds. Don’t mention other brands.")
                            .trimType(.body).foregroundStyle(Palette.dim).padding(.horizontal, 17).padding(.vertical, 20).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Brief")
            Button("Make the checklist") {
                isWriting = false
                if let found = BriefReader.brief(from: text) { (brief, problem) = (found, nil) } else { problem = "Scout couldn’t find anything to check in that. Add a check yourself." }
            }
            .buttonStyle(.primary).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            HStack(spacing: 10) {
                Button("Open a document") { isImporting = true }.buttonStyle(.soft)
                Button("Add a check") { editing = .blank }.buttonStyle(.soft)
            }
        }
    }

    @ViewBuilder private func list(_ brief: Brief) -> some View {
        ListBox {
            ForEach(brief.requirements, id: \.id) { requirement in
                ActionRow(requirement.title, detail: requirement.rule.kind.words, token: Token(requirement.rule.kind.symbol, tint: .lilac), symbol: "pencil") {
                    editing = requirement
                }
            }
        }
        HStack(spacing: 10) {
            Button("Add a check") { editing = .blank }.buttonStyle(.soft)
            Button("Remove brief") { (self.brief, text) = (nil, "") }.buttonStyle(.soft)
        }
        .padding(.top, 12)
        if let source = brief.sourceText {
            DisclosureGroup { Text(source).trimType(.small).foregroundStyle(Palette.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6).textSelection(.enabled) } label: {
                Text("What you pasted").trimType(.bodyBold).foregroundStyle(Palette.text)
            }
            .tint(Palette.dim).padding(.top, 16)
        }
    }

    private static func text(in url: URL) -> String? {
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        let found: String?
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
            found = PDFDocument(url: url)?.string
        } else if url.pathExtension.lowercased() == "rtf" {
            found = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        } else {
            found = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        }
        guard let found, !found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return String(found.prefix(20_000))
    }
}

extension Requirement: @retroactive Identifiable {
    static var blank: Requirement { Requirement(id: .unique(), title: "", rule: .spoken("")) }
}

extension Requirement.Rule {
    enum Kind: String, CaseIterable, Identifiable {
        case spoken, neverSpoken, shorterThan, atLeast, onScreen, visual, other
        var id: Self { self }

        var words: String {
            switch self {
            case .spoken: "Must be said"
            case .neverSpoken: "Must not be said"
            case .shorterThan: "Longest it can be"
            case .atLeast: "Shortest it can be"
            case .onScreen: "Text on screen"
            case .visual: "Must be shown"
            case .other: "Something else"
            }
        }

        var symbol: String {
            switch self {
            case .spoken: "quote.bubble.fill"
            case .neverSpoken: "nosign"
            case .shorterThan, .atLeast: "timer"
            case .onScreen: "textformat"
            case .visual: "eye.fill"
            case .other: "checklist"
            }
        }

        var isLength: Bool { self == .shorterThan || self == .atLeast }
    }

    var kind: Kind {
        switch self {
        case .spoken: .spoken
        case .neverSpoken: .neverSpoken
        case .shorterThan, .noLongerThan: .shorterThan
        case .atLeast: .atLeast
        case .onScreen: .onScreen
        case .visual: .visual
        case .other: .other
        }
    }

    var words: String {
        switch self {
        case .spoken(let text), .neverSpoken(let text), .onScreen(let text), .visual(let text), .other(let text): text
        case .shorterThan, .noLongerThan, .atLeast: ""
        }
    }

    var seconds: Int? {
        switch self {
        case .shorterThan(let time), .noLongerThan(let time), .atLeast(let time): Int(time.seconds.rounded())
        default: nil
        }
    }
}

private struct RequirementSheet: View {
    let requirement: Requirement
    /// Nil means the creator removed it.
    let done: (Requirement?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Requirement.Rule.Kind.spoken
    @State private var words = ""
    @State private var seconds = 30

    var body: some View {
        SheetPage(title: requirement.title.isEmpty ? "Add a check" : "Edit check") {
            ListBox {
                HStack {
                    Text("Kind").trimType(.bodyBold).foregroundStyle(Palette.text)
                    Spacer()
                    Picker("Kind", selection: $kind) { ForEach(Requirement.Rule.Kind.allCases) { Text($0.words).tag($0) } }.tint(Palette.action)
                }
                .frame(minHeight: 57).rowLine()
                if kind.isLength {
                    Stepper(value: $seconds, in: 1...600) { Text(TimeText.count(seconds, "second")).trimType(.bodyBold).foregroundStyle(Palette.text) }
                        .frame(minHeight: 57).rowLine()
                } else {
                    TextField(kind == .spoken || kind == .neverSpoken ? "The exact words" : "What to look for", text: $words, axis: .vertical)
                        .trimType(.body).lineLimit(1...5).padding(.vertical, 16).rowLine()
                }
            }
            Text(note).trimType(.small).foregroundStyle(Palette.dim).padding(.vertical, 12)
            Button("Save check") { done(result); dismiss() }.buttonStyle(.primary).disabled(result == nil)
            if !requirement.title.isEmpty {
                Button("Remove check") { done(nil); dismiss() }.buttonStyle(LinkButtonStyle(colour: Palette.critical)).frame(maxWidth: .infinity)
            }
        }
        .onAppear { (kind, words, seconds) = (requirement.rule.kind, requirement.rule.words, requirement.rule.seconds ?? 30) }
    }

    private var note: String {
        switch kind {
        case .spoken, .neverSpoken: "Scout listens for this in the finished cut. Captions don’t count as saying it."
        case .shorterThan, .atLeast: "Scout compares this with the finished length."
        case .onScreen, .visual, .other: "Scout can’t see this for itself, so it asks you to look before you save."
        }
    }

    private var result: Requirement? {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule: Requirement.Rule
        switch kind {
        case .spoken: rule = .spoken(words)
        case .neverSpoken: rule = .neverSpoken(words)
        case .shorterThan: rule = .shorterThan(.seconds(Int64(seconds)))
        case .atLeast: rule = .atLeast(.seconds(Int64(seconds)))
        case .onScreen: rule = .onScreen(words)
        case .visual: rule = .visual(words)
        case .other: rule = .other(words)
        }
        guard kind.isLength || !words.isEmpty else { return nil }
        // An unchanged rule keeps the wording it came with, such as "up to" rather than "under".
        if rule.kind == requirement.rule.kind, rule.words == requirement.rule.words, rule.seconds == requirement.rule.seconds { return requirement }
        return Requirement(id: requirement.id, title: BriefReader.title(for: rule), rule: rule)
    }
}
