import SwiftUI
import TrimCore
import TrimMedia

/// Every first line there is, each one running into the rest of the video. Picking one changes only how the video starts.
struct HooksSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var choice: HookChoice?

    var body: some View {
        let hooks = editor.state.hookChoices(in: editor.material)
        SheetPage(title: "Hooks") {
            if hooks.count > 1 {
                SheetCopy("Play each hook with what comes after it. The rest of your video stays the same.")
                let tiles = ForEach(Array(hooks.enumerated()), id: \.element) { index, hook in tile(index + 1, hook) }
                if hooks.count == 2 {
                    HStack(alignment: .top, spacing: 12) { tiles }
                } else {
                    ScrollView(.horizontal) { HStack(alignment: .top, spacing: 12) { tiles.frame(width: 146) } }.scrollClipDisabled().scrollIndicators(.hidden)
                }
                if case .filmed = choice { replaced.padding(.top, 14) }
                if let warning { Notice(text: warning).padding(.top, 12) }
                Button { use() } label: { Label(title(hooks), systemImage: "square.3.layers.3d") }.buttonStyle(.primary).padding(.top, 14)
                    .disabled(choice == current).accessibilityIdentifier("use-hook")
                Button("Film another hook", systemImage: "video.fill") { editor.filmHook() }.buttonStyle(.soft).padding(.top, 10).accessibilityIdentifier("film-hook")
            } else {
                SheetCopy("The hook is your first line, the one that makes people stay. Film it again a different way, then pick the one that works best. The rest of your video stays the same.")
                Button("Film another hook", systemImage: "video.fill") { editor.filmHook() }.buttonStyle(.primary).accessibilityIdentifier("film-hook")
            }
        }
        .onAppear { choice = choice ?? editor.newHook.map(HookChoice.filmed) ?? current }
    }

    private var current: HookChoice { editor.state.currentHook(in: editor.material) }

    // MARK: The hooks

    /// The chosen one plays in its own tile, and the others wait with a still.
    private func tile(_ number: Int, _ hook: HookChoice) -> some View {
        let isChosen = choice == hook
        return VStack(alignment: .leading, spacing: 9) {
            if isChosen, let next = state(with: hook) {
                MiniPlayer(plan: editor.plan(for: next), loop: 0...audition(hook, in: next), height: 232, isMarked: true)
            } else {
                Button { pick(hook) } label: { still(hook) }.buttonStyle(.press).accessibilityLabel("Play hook \(number)")
            }
            Button { pick(hook) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Hook \(number)").trimType(.bodyBold).foregroundStyle(Palette.text)
                        if isChosen { Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.action).accessibilityHidden(true) }
                    }
                    Text(editor.material.words(of: hook, in: editor.state).map { "“\($0)”" } ?? "No words").trimType(.small).foregroundStyle(Palette.dim).lineLimit(3)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading).contentShape(Rectangle())
            }
            .buttonStyle(.press).accessibilityAddTraits(isChosen ? .isSelected : []).accessibilityIdentifier("hook-\(number)")
        }
        .frame(maxWidth: .infinity)
    }

    private func still(_ hook: HookChoice) -> some View {
        let start = lines(of: hook).first
        return FrameImage(url: start.flatMap { editor.material.asset($0.asset) }.map(editor.app.original),
                          time: (start?.range.start ?? .zero) + .milliseconds(500), height: 240)
            .aspectRatio(editor.ratio, contentMode: .fit).clipShape(.rect(cornerRadius: 18, style: .continuous))
            .overlay { PlayMark(size: 44) }
            .frame(height: 232).frame(maxWidth: .infinity)
    }

    private func pick(_ hook: HookChoice) {
        guard choice != hook else { return }
        Feedback.send(.choice)
        choice = hook
    }

    /// The footage a hook is made of.
    private func lines(of hook: HookChoice) -> [HookLine] {
        func whole(_ ids: [SegmentID]) -> [HookLine] { ids.compactMap(editor.material.segment).map { HookLine(asset: $0.assetID, range: $0.range) } }
        switch hook {
        case .take(let take): return whole(editor.material.line(ofTake: take).map(\.id))
        case .filmed(let id): return whole(editor.state.hooks?.filmed.first { $0.id == id }?.segments ?? [])
        case .first:
            let marked = editor.state.hooks?.replaced ?? []
            return marked.isEmpty ? editor.state.suggestedHook(in: editor.material) : marked
        }
    }

    private func state(with hook: HookChoice) -> EditState? {
        try? editor.state.applying(editor.state.using(hook, in: editor.material), origin: .creator, material: editor.material)
    }

    /// The hook and about two seconds of what follows.
    private func audition(_ hook: HookChoice, in next: EditState) -> Double {
        let timeline = next.timeline(in: editor.material)
        let ends = lines(of: hook).flatMap { line in
            timeline.clips.filter { $0.assetID == line.asset && $0.source.overlaps(line.range) && !($0.source.end > line.range.end) }.map(\.end.seconds)
        }
        return min((ends.max() ?? 3) + 2.2, timeline.duration.seconds)
    }

    private func title(_ hooks: [HookChoice]) -> String {
        let number = (choice.flatMap(hooks.firstIndex(of:)) ?? 0) + 1
        if choice == current { return "Hook \(number) is in the cut" }
        let isLocked = choice.map { editor.state.using($0, in: editor.material) }?.contains { if case .unlock = $0 { true } else { false } } ?? false
        return isLocked ? "Unlock and use hook \(number)" : "Use hook \(number)"
    }

    // MARK: What a new hook replaces

    private var replaced: some View {
        let lines = editor.state.hookCandidates(in: editor.material, limit: 5)
        let marked = editor.state.hooks?.replaced ?? []
        func isMarked(_ line: HookLine) -> Bool { marked.contains { $0.asset == line.asset && $0.range.overlaps(line.range) } }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Your new hook replaces").trimType(.bodyBold).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            ListBox {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, candidate in
                    let isOn = isMarked(candidate.line)
                    Button {
                        let next = lines.map(\.line).filter { $0 == candidate.line ? !isOn : isMarked($0) }
                        editor.apply([.setHookLines(next)], "Changed what the hook replaces")
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(isOn ? Palette.action : Palette.dim).accessibilityHidden(true)
                            Text(candidate.text).trimType(.body, size: 16).strikethrough(isOn).foregroundStyle(isOn ? Palette.dim : Palette.text)
                                .multilineTextAlignment(.leading).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(.press).rowLine().accessibilityLabel(candidate.text).accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityHint(isOn ? "Plays this line again" : "Leaves this line out with the new hook").accessibilityIdentifier("replaced-\(index + 1)")
                }
            }
            Text("Tap a line to change that. Nothing else is touched.").trimType(.small).foregroundStyle(Palette.dim)
        }
    }

    // MARK: Using one

    /// Says before the swap, not after, when a line the brief needs would go with the other hook.
    private var warning: String? {
        guard let choice, choice != current, let next = state(with: choice) else { return nil }
        let now = Set(editor.project.briefResults.filter(\.needsAttention).map(\.requirement.id))
        let lost = BriefChecker.results(for: next, material: editor.material).first { result in
            if case .missing = result.status { !now.contains(result.requirement.id) } else { false }
        }
        return lost.map { "Scout found this with the other hook only: \($0.requirement.title). You can bring it back from Brief." }
    }

    private func use() {
        guard let choice, let index = editor.state.hookChoices(in: editor.material).firstIndex(of: choice) else { return }
        if editor.apply(editor.state.using(choice, in: editor.material), "Used hook \(index + 1)", feedback: .cut) {
            editor.player.scrub(to: 0)
            dismiss()
        }
    }
}
