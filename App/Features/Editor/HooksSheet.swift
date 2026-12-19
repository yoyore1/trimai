import SwiftUI
import TrimCore
import TrimMedia

/// Compare the openings that were filmed, each one running into the next line.
struct HooksSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var choice: SegmentID?

    var body: some View {
        SheetPage(title: "Choose an opening") {
            if let group = editor.material.opening, group.takes.count > 1 {
                SheetCopy("Preview either hook with the next line. Your other edits stay in place.")
                let tiles = ForEach(Array(group.takes.enumerated()), id: \.element) { index, take in tile(index + 1, take, in: group) }
                if group.takes.count == 2 {
                    HStack(alignment: .top, spacing: 12) { tiles }
                } else {
                    ScrollView(.horizontal) { HStack(alignment: .top, spacing: 12) { tiles.frame(width: 146) } }.scrollClipDisabled()
                }
                if let warning = warning(in: group) { Notice(text: warning).padding(.top, 12) }
                Button { use(in: group) } label: { Label(title(in: group), systemImage: "square.3.layers.3d") }.buttonStyle(.primary).padding(.top, 14)
                    .disabled(choice == editor.state.chosenTakes[group.id]).accessibilityIdentifier("use-hook")
            } else {
                SheetCopy("Only one opening was filmed for this video. Say your first line two different ways next time, and both show up here to compare.")
            }
        }
        .onAppear { choice = choice ?? editor.material.opening.flatMap { editor.state.chosenTakes[$0.id] } }
    }

    /// The chosen opening plays in its own tile, and the others wait with a still.
    private func tile(_ number: Int, _ take: SegmentID, in group: TakeGroup) -> some View {
        let isChosen = choice == take
        return VStack(alignment: .leading, spacing: 9) {
            if isChosen, let next = state(with: take, in: group) {
                MiniPlayer(plan: RenderPlan(state: next, material: editor.material, originals: editor.app.original),
                           loop: 0...audition(take, in: next.timeline(in: editor.material)), height: 232)
                    .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.apricot, lineWidth: 3).aspectRatio(9 / 16, contentMode: .fit).allowsHitTesting(false) }
            } else {
                Button { pick(take) } label: { still(take) }.buttonStyle(.press).accessibilityLabel("Play hook \(number)")
            }
            Button { pick(take) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Hook \(number)").trimType(.bodyBold).foregroundStyle(Palette.text)
                        if isChosen { Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.action).accessibilityHidden(true) }
                    }
                    Text(editor.material.label(ofTake: take)).trimType(.small).foregroundStyle(Palette.dim).lineLimit(3)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading).contentShape(Rectangle())
            }
            .buttonStyle(.press).accessibilityAddTraits(isChosen ? .isSelected : []).accessibilityIdentifier("hook-\(number)")
        }
        .frame(maxWidth: .infinity)
    }

    private func still(_ take: SegmentID) -> some View {
        let segment = editor.material.segment(take)
        return FrameImage(url: segment.flatMap { editor.material.asset($0.assetID) }.map(editor.app.original),
                          time: (segment?.range.start ?? .zero) + .milliseconds(500), height: 240)
            .aspectRatio(9 / 16, contentMode: .fit).clipShape(.rect(cornerRadius: 18, style: .continuous))
            .overlay { PlayMark(size: 44) }
            .frame(height: 232).frame(maxWidth: .infinity)
    }

    private func pick(_ take: SegmentID) {
        guard choice != take else { return }
        Feedback.send(.choice)
        choice = take
    }

    private var lockedTake: SegmentID? {
        editor.material.opening.flatMap { editor.state.chosenTakes[$0.id] }.flatMap { editor.state.isProtected($0) ? $0 : nil }
    }

    private func operations(for take: SegmentID, in group: TakeGroup) -> [EditOperation] {
        let unlock = lockedTake.flatMap { $0 == take ? nil : EditOperation.unlock($0) }
        return [unlock, .chooseTake(group: group.id, take: take)].compactMap { $0 }
    }

    private func state(with take: SegmentID?, in group: TakeGroup) -> EditState? {
        guard let take else { return nil }
        return try? editor.state.applying(operations(for: take, in: group), origin: .creator, material: editor.material)
    }

    /// The hook and about two seconds of what follows.
    private func audition(_ take: SegmentID?, in timeline: Timeline) -> Double {
        let line = take.map(editor.material.line) ?? []
        let end = line.compactMap { timeline.clips(for: $0.id).last?.end.seconds }.max() ?? 3
        return min(end + 2.2, timeline.duration.seconds)
    }

    private func title(in group: TakeGroup) -> String {
        let number = choice.flatMap(group.takes.firstIndex(of:)).map { $0 + 1 } ?? 1
        if choice == editor.state.chosenTakes[group.id] { return "Hook \(number) is in the cut" }
        return lockedTake == nil ? "Use hook \(number)" : "Unlock and use hook \(number)"
    }

    /// Says before the swap, not after, when a line the brief needs would go with the other opening.
    private func warning(in group: TakeGroup) -> String? {
        guard let next = state(with: choice, in: group), next != editor.state else { return nil }
        let now = Set(editor.project.briefResults.filter(\.needsAttention).map(\.requirement.id))
        let lost = BriefChecker.results(for: next, material: editor.material).first { result in
            if case .missing = result.status { !now.contains(result.requirement.id) } else { false }
        }
        return lost.map { "Scout found this with the other opening only: \($0.requirement.title). You can bring it back from Brief." }
    }

    private func use(in group: TakeGroup) {
        guard let choice, let number = group.takes.firstIndex(of: choice) else { return }
        if editor.apply(operations(for: choice, in: group), "Used hook \(number + 1)", feedback: .cut) { dismiss() }
    }
}
