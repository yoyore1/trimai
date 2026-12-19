import SwiftUI
import TrimCore

/// Scout's checks against the cut as it is now, with the evidence one tap away.
struct BriefSheet: View {
    let editor: EditorModel
    @State private var isEditing = false
    @State private var playing: PreviewRequest?
    @State private var opened: SegmentID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: "Brand brief") {
            if editor.state.brief == nil || isEditing {
                BriefEditor(brief: Binding { editor.state.brief } set: { editor.apply([.setBrief($0)], $0 == nil ? "Removed the brief" : "Changed the brief") })
                if editor.state.brief != nil { Button("Show the results") { isEditing = false }.buttonStyle(.primary).padding(.top, 14) }
            } else {
                results
            }
        }
        .sheet(item: $playing) { PreviewSheet(request: $0) }
        .sheet(item: Binding { opened.map(Opened.init) } set: { opened = $0?.id }) { MomentSheet(editor: editor, id: $0.id) }
    }

    private struct Opened: Identifiable { let id: SegmentID }

    @ViewBuilder private var results: some View {
        let results = editor.project.briefResults
        let open = results.filter(\.needsAttention).count
        HStack(spacing: 13) {
            Image("TrimScout").resizable().scaledToFit().frame(width: 58, height: 58).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline(open, of: results.count)).trimType(.action).foregroundStyle(Palette.text).accessibilityIdentifier("brief-headline")
                Text("Checked against this version. The brand still has the final say.").trimType(.small).foregroundStyle(Palette.dim)
            }
        }
        .padding(.bottom, 14)
        ListBox { ForEach(results, id: \.requirement.id) { row($0) } }
        let moments = editor.project.openReviewItems.count - open
        if moments > 0 { Button("Check \(TimeText.count(moments, "moment"))") { editor.sheet = .review }.buttonStyle(.soft).padding(.top, 12) }
        HStack(spacing: 10) {
            Button("Edit checks") { isEditing = true }
            Button("Remove brief") { editor.apply([.setBrief(nil)], "Removed the brief") }
        }
        .buttonStyle(.soft).padding(.top, 12)
    }

    private func headline(_ open: Int, of count: Int) -> String {
        if open == 0 { return count == 1 ? "The check passed" : "All \(count) checks passed" }
        return open == 1 ? "One thing to check" : "\(open) things to check"
    }

    private func row(_ result: RequirementResult) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol(result.status)).font(.system(size: 21)).foregroundStyle(result.needsAttention ? Palette.action : Palette.onMint)
                    .frame(width: 26).padding(.top, 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.requirement.title).trimType(.bodyBold).foregroundStyle(Palette.text)
                    Text(detail(result)).trimType(.small).foregroundStyle(Palette.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions(result).padding(.leading, 38)
        }
        .padding(.vertical, 12).rowLine()
        .accessibilityElement(children: .contain).accessibilityIdentifier("check-\(result.requirement.id)")
    }

    private func symbol(_ status: RequirementStatus) -> String {
        switch status {
        case .found, .confirmedByCreator: "checkmark.circle.fill"
        case .missing, .broken: "exclamationmark.circle.fill"
        case .checkManually: "eye.circle.fill"
        }
    }

    private func detail(_ result: RequirementResult) -> String {
        switch result.status {
        case .found(let evidence):
            guard let evidence, let time = editor.timeline.timelineTime(forSource: evidence.source.start, in: asset(evidence)) else {
                return "Found · \(TimeText.clock(editor.timeline.duration)) long"
            }
            return "Found at \(TimeText.clock(time))"
        case .missing(let recovery):
            if let recovery { return "Missing · In the original at \(TimeText.clock(recovery.source.start))" }
            return result.requirement.rule.kind.isLength ? "This cut is \(TimeText.clock(editor.timeline.duration))" : "Missing · Not in any of your footage"
        case .broken(let evidence):
            return "Said in the original at \(TimeText.clock(evidence.source.start))"
        case .checkManually(let reason): return reason
        case .confirmedByCreator: return "You checked this"
        }
    }

    private func asset(_ evidence: SpokenEvidence) -> AssetID { editor.material.segment(evidence.segmentID)?.assetID ?? "" }

    @ViewBuilder private func actions(_ result: RequirementResult) -> some View {
        Flow(spacing: 8) {
            switch result.status {
            case .found(let evidence):
                if let evidence { small("Play it") { play(evidence) } }
            case .missing(let recovery):
                if let recovery {
                    small(restoreTitle(recovery), isMain: true) { restore(recovery) }.accessibilityIdentifier("restore-line")
                    small("View original") { play(recovery) }
                } else if result.requirement.rule.kind == .spoken {
                    small("Film this line", isMain: true) { film(result.requirement) }
                }
            case .broken(let evidence):
                small("Play it") { play(evidence) }
                small("Change this moment", isMain: true) { opened = evidence.segmentID }
            case .checkManually:
                small("I checked it", isMain: true) { editor.apply([.confirm(result.requirement.id)], "Checked the brief") }
                small("Watch the cut") { dismiss(); editor.player.scrub(to: 0); editor.player.play() }
            case .confirmedByCreator: EmptyView()
            }
        }
    }

    private func small(_ title: String, isMain: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).trimType(.smallBold).foregroundStyle(isMain ? Palette.onApricot : Palette.text)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(isMain ? Palette.apricot : Palette.soft, in: .capsule).frame(minHeight: 44)
        }
        .buttonStyle(.press)
    }

    private func play(_ evidence: SpokenEvidence) {
        guard let segment = editor.material.segment(evidence.segmentID) else { return }
        playing = editor.preview(segment)
    }

    private func restoring(_ evidence: SpokenEvidence) -> EditOperation {
        if let take = editor.material.take(including: evidence.segmentID), let group = editor.material.takeGroup(containing: take),
           editor.state.chosenTakes[group.id] != take {
            return .chooseTake(group: group.id, take: take)
        }
        return .restoreRange(evidence.segmentID)
    }

    private func restoreTitle(_ evidence: SpokenEvidence) -> String {
        guard let next = try? editor.state.applying([restoring(evidence)], origin: .creator, material: editor.material) else { return "Restore" }
        let added = Int((next.timeline(in: editor.material).duration - editor.timeline.duration).seconds.rounded())
        return added == 0 ? "Restore" : "Restore · \(added > 0 ? "+" : "−")\(abs(added))s"
    }

    private func restore(_ evidence: SpokenEvidence) { editor.apply([restoring(evidence)], "Restored a line") }

    private func film(_ requirement: Requirement) {
        editor.leaveSheet { editor.app.camera = .pickup(editor.project.id, line: requirement.rule.words) }
    }
}
