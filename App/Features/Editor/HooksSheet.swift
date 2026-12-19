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
                if let next = state(with: choice, in: group) {
                    let timeline = next.timeline(in: editor.material)
                    MiniPlayer(plan: RenderPlan(state: next, material: editor.material, originals: editor.app.original),
                               loop: 0...audition(choice, in: timeline), height: 220)
                        .padding(.bottom, 12)
                }
                ListBox {
                    ForEach(Array(group.takes.enumerated()), id: \.element) { index, take in row(index + 1, take, in: group) }
                }
                if let warning = warning(in: group) { Notice(text: warning).padding(.top, 12) }
                Button(title(in: group)) { use(in: group) }.buttonStyle(.primary).padding(.top, 14)
                    .disabled(choice == editor.state.chosenTakes[group.id]).accessibilityIdentifier("use-hook")
            } else {
                SheetCopy("Only one opening was filmed for this video. Say your first line two different ways next time, and both show up here to compare.")
            }
        }
        .onAppear { choice = choice ?? editor.material.opening.flatMap { editor.state.chosenTakes[$0.id] } }
    }

    private func row(_ number: Int, _ take: SegmentID, in group: TakeGroup) -> some View {
        let segment = editor.material.segment(take)
        let isChosen = choice == take
        return Button { Feedback.send(.choice); choice = take } label: {
            HStack(spacing: 13) {
                FrameImage(url: segment.flatMap { editor.material.asset($0.assetID) }.map(editor.app.original),
                           time: (segment?.range.start ?? .zero) + .milliseconds(500), height: 66)
                    .frame(width: 48, height: 62).clipShape(.rect(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hook \(number)").trimType(.bodyBold).foregroundStyle(Palette.text)
                    Text(segment?.label ?? "").trimType(.small).foregroundStyle(Palette.dim).lineLimit(3)
                    if let segment { Text(TimeText.clock(segment.range.duration)).trimType(.caption).foregroundStyle(Palette.dim).monospacedDigit() }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 23))
                    .foregroundStyle(isChosen ? Palette.action : Palette.dim).accessibilityHidden(true)
            }
            .padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.press).rowLine()
        .accessibilityAddTraits(isChosen ? .isSelected : []).accessibilityIdentifier("hook-\(number)")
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
        let end = take.flatMap { timeline.clips(for: $0).last?.end.seconds } ?? 3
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
        return lost.map { "“\($0.requirement.title)” was filmed with the other opening, so it leaves too. You can bring it back from Brief." }
    }

    private func use(in group: TakeGroup) {
        guard let choice, let number = group.takes.firstIndex(of: choice) else { return }
        if editor.apply(operations(for: choice, in: group), "Used hook \(number + 1)", feedback: .cut) { dismiss() }
    }
}
