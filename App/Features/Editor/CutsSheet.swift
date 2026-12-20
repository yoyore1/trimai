import SwiftUI
import TrimCore
import TrimMedia

private struct OpenMoment: Identifiable { let id: SegmentID }

/// Everything that was filmed, what happened to it and why.
struct CutsSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var opened: OpenMoment?
    @State private var showsPauses = false

    var body: some View {
        let report = editor.state.report(in: editor.material)
        let pauses = report.filter { $0.segment.kind == .silence && $0.segment.range.duration < .milliseconds(1500) && !$0.isProtected }
        SheetPage(title: "Review cuts") {
            SheetCopy(summary)
            if editor.material.hasUnheardSpeech {
                Notice(text: "Words couldn’t be read from this clip, so only long silences were cut. Check Language in Preferences, or allow speech recognition in Settings.")
                    .padding(.bottom, 12)
            }
            Text("Pauses between lines").trimType(.bodyBold).foregroundStyle(Palette.text).padding(.bottom, 8)
            Segments(options: [(.relaxed, "Relaxed"), (.natural, "Natural"), (.tight, "Tight")],
                     selection: Binding { editor.state.pace } set: { editor.apply([.setPace($0)], "Changed the pace", feedback: .cut) })
                .padding(.bottom, 14)
            ListBox {
                ActionRow("Watch original", detail: "Everything you filmed · \(TimeText.clock(filmed))", token: Token("eye")) { dismiss(); editor.compare(true, play: true) }
                ForEach(report.filter { showsPauses || !pauses.contains($0) }) { moment in row(moment) }
            }
            if !pauses.isEmpty {
                Button(showsPauses ? "Hide short pauses" : "Show \(TimeText.count(pauses.count, "short pause"))") { showsPauses.toggle() }
                    .buttonStyle(.textLink).frame(maxWidth: .infinity)
            }
            Button("Done") { dismiss() }.buttonStyle(.primary).padding(.top, 14)
        }
        .sheet(item: $opened) { MomentSheet(editor: editor, id: $0.id) }
    }

    private var filmed: MediaTime { editor.material.assets.reduce(MediaTime.zero) { $0 + $1.duration } }

    private var summary: String {
        let before = filmed
        let (from, to) = (Int(before.seconds.rounded()), Int(editor.timeline.duration.seconds.rounded()))
        guard to < from else { return "Nothing has been cut. The original stays intact." }
        return from < 120 ? "From \(from) seconds to \(to). The original stays intact."
            : "From \(TimeText.clock(before)) to \(TimeText.clock(editor.timeline.duration)). The original stays intact."
    }

    private func row(_ moment: MomentReport) -> some View {
        Button { opened = OpenMoment(id: moment.id) } label: {
            HStack(spacing: 13) {
                FrameImage(url: editor.material.asset(moment.segment.assetID).map(editor.app.original),
                           time: moment.segment.range.start + .milliseconds(200), height: 54)
                    .frame(width: 42, height: 54).clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .opacity(moment.isInCut ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 3) {
                    Text(moment.segment.label).trimType(.bodyBold, size: 15).foregroundStyle(Palette.text).lineLimit(2)
                    Text("\(TimeText.clock(moment.segment.range.start)) · \(moment.statusText)").trimType(.small)
                        .foregroundStyle(moment.isInCut ? Palette.onMint : Palette.dim)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if moment.isProtected { Image(systemName: "lock.fill").font(.system(size: 13)).foregroundStyle(Palette.dim).accessibilityHidden(true) }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.dim).accessibilityHidden(true)
            }
            .padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.press).rowLine().accessibilityIdentifier("moment-\(moment.id)")
    }
}

/// One moment up close: play it, trim it, cut a part out, move it, zoom in, protect it, or take it out.
struct MomentSheet: View {
    let editor: EditorModel
    let id: SegmentID
    @Environment(\.dismiss) private var dismiss
    @State private var range = MediaRange(start: .zero, end: .zero)
    @State private var played: MediaRange?

    var body: some View {
        if let moment = editor.state.report(in: editor.material).first(where: { $0.id == id }),
           let asset = editor.material.asset(moment.segment.assetID) {
            SheetPage(title: moment.isInCut ? "In your cut" : "Left out") {
                content(moment, editor.app.original(asset))
            }
            .onAppear {
                let trim = editor.state.edits[id]?.trim ?? moment.segment.range
                (range, played) = (trim, trim)
            }
        }
    }

    @ViewBuilder private func content(_ moment: MomentReport, _ url: URL) -> some View {
        let segment = moment.segment
        if let played { MiniPlayer(plan: RenderPlan(clips: [(url, played)], shape: editor.state.shape), height: 220).padding(.bottom, 12) }
        Text(segment.label).trimType(.bodyBold).foregroundStyle(Palette.text)
        Text("\(TimeText.clock(segment.range.start)) in the original · \(moment.statusText)").trimType(.small).foregroundStyle(Palette.dim)
            .padding(.top, 3).padding(.bottom, 12)

        if moment.isInCut, segment.range.duration > .milliseconds(600) {
            RangeStrip(url: url, bounds: segment.range, selection: $range, minimum: 0.2) { played = range }
            HStack(spacing: 10) {
                Button("Keep only this part") { act([.trimRange(id, to: range)], "Trimmed a moment", .cut) }
                    .disabled(range == (editor.state.edits[id]?.trim ?? segment.range))
                Button("Cut this part") { act([.cutRange(id, range)], "Cut part of a moment", .cut); reset(segment) }
                    .disabled(range == segment.range)
            }
            .buttonStyle(.soft).disabled(moment.isProtected).padding(.vertical, 12)
            if editor.state.edits[id]?.trim != nil || editor.state.edits[id]?.holes.isEmpty == false {
                Button("Bring back the whole moment") { act([.restoreRange(id)], "Restored a moment", .choice); reset(segment) }
                    .buttonStyle(.textLink).frame(maxWidth: .infinity)
            }
        }
        if moment.isInCut { controls(moment).padding(.bottom, 12) }
        mainButton(moment)
    }

    private func controls(_ moment: MomentReport) -> some View {
        let index = editor.place(of: id)
        let count = editor.movable.count
        return ListBox {
            ToggleRow("Protect", detail: "Nothing automatic can cut it", token: Token("lock.fill", tint: .mint), isOn: Binding {
                editor.state.isProtected(id)
            } set: { isOn in
                editor.apply([isOn ? .keepRange(id) : .unlock(id)], isOn ? "Protected a moment" : "Unlocked a moment", feedback: nil)
            })
            HStack {
                RowLabel(token: Token("plus.magnifyingglass", tint: .butter), title: "Zoom in") { EmptyView() }
                Picker("Zoom in", selection: Binding { editor.state.edits[id]?.zoom?.percent ?? 100 } set: { percent in
                    editor.apply([.zoom(id, percent == 100 ? nil : Zoom(percent: percent))], percent == 100 ? "Removed a zoom" : "Zoomed in")
                }) {
                    Text("Off").tag(100)
                    ForEach([110, 125, 150, 200], id: \.self) { Text("\($0)%").tag($0) }
                }
                .tint(Palette.action)
            }
            .rowLine()
            HStack {
                RowLabel(token: Token("gauge.with.needle", tint: .lilac), title: "Speed") { EmptyView() }
                Picker("Speed", selection: Binding { editor.state.edits[id]?.speed ?? editor.state.speed ?? 100 } set: {
                    editor.apply([.speed(id, $0)], "Changed the speed of a moment")
                }) {
                    ForEach(Speed.choices, id: \.self) { Text(SpeedText.times($0)).tag($0) }
                }
                .tint(Palette.action)
            }
            .rowLine()
            if let index, count > 1 {
                if index > 0 {
                    ActionRow("Move earlier", token: Token("arrow.up", tint: .neutral), symbol: "arrow.up") {
                        editor.move(id, isEarlier: true)
                    }
                }
                if index < count - 1 {
                    ActionRow("Move later", token: Token("arrow.down", tint: .neutral), symbol: "arrow.down") {
                        editor.move(id, isEarlier: false)
                    }
                }
            }
        }
    }

    @ViewBuilder private func mainButton(_ moment: MomentReport) -> some View {
        if case .otherTake = moment.status {
            let isHook = editor.state.hooks?.filmed.contains { $0.segments.contains(id) } == true
            Button(isHook ? "Use this hook" : "Use this take") {
                if act(editor.state.bringingBack(id, in: editor.material), isHook ? "Switched hooks" : "Switched takes", .cut) { dismiss() }
            }
            .buttonStyle(.primary)
        } else if moment.isInCut {
            Button(moment.isProtected ? "Unlock and take it out" : "Take it out") {
                if act(moment.isProtected ? [.unlock(id), .removeRange(id)] : [.removeRange(id)], "Took out a moment", .cut) { dismiss() }
            }
            .buttonStyle(.soft)
        } else {
            Button("Restore") { if act([.restoreRange(id)], "Restored a moment", .choice) { dismiss() } }.buttonStyle(.primary)
                .accessibilityIdentifier("restore")
        }
    }

    @discardableResult
    private func act(_ operations: [EditOperation], _ summary: String, _ feedback: Feedback.Event) -> Bool {
        editor.apply(operations, summary, feedback: feedback)
    }

    private func reset(_ segment: SourceSegment) { (range, played) = (segment.range, segment.range) }
}
