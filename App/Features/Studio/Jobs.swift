import SwiftUI
import TrimCore

extension JobFailure {
    var words: String {
        switch self {
        case .missingFile: "The original clip is gone."
        case .unreadable: "This clip can’t be read."
        case .noSpace: "Your iPhone is out of storage."
        case .needsPlan: "This needs a plan."
        case .notEnoughMinutes: "There aren’t enough minutes left."
        case .needsDownload: "Your iPhone needs to download its speech files once. Connect to the internet and try again."
        case .unexpected: "Something went wrong. Your clip is safe."
        }
    }
}

struct JobRow: View {
    let job: ProcessingJob
    @Environment(AppModel.self) private var app

    var body: some View {
        RowLabel(token: job.failure == nil ? Token("waveform", tint: .peach) : Token("exclamationmark.triangle.fill", tint: .butter),
                 title: job.title, detail: job.failure?.words ?? job.statusText) {
            if job.isRunning { ProgressView().controlSize(.small).accessibilityLabel("Working") }
            if job.failure?.canRetry == true { Button("Retry") { app.retry(job.id) }.buttonStyle(.textLink) }
            Button("Cancel \(job.title)", systemImage: "xmark") { app.cancel(job.id) }
                .labelStyle(.iconOnly).foregroundStyle(Palette.dim).frame(minWidth: 44, minHeight: 44)
        }
        .rowLine()
    }
}

struct ActivitySheet: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SheetPage(title: "Activity") {
            if app.queue.jobs.isEmpty {
                SheetCopy("Nothing is being worked on. New videos show their progress here.")
            } else {
                SheetCopy("Videos are cut one at a time. Leaving TrimAI pauses the work, and it carries on when you’re back.")
                ListBox { ForEach(app.queue.jobs) { JobRow(job: $0) } }
            }
            let ready = app.projects.filter { !$0.isCurrentRevisionSaved }.prefix(3)
            if !ready.isEmpty {
                SectionTitle("Ready")
                ListBox {
                    ForEach(Array(ready), id: \.id) { project in
                        ActionRow(project.title, detail: project.metaText, token: Token("sparkles", tint: .mint)) {
                            app.leaveSheet { app.open(project.id) }
                        }
                    }
                }
            }
        }
    }
}

/// Real stages of real work. Nothing here runs on a timer.
struct ProcessingSheet: View {
    let jobs: [ProjectID]
    @Environment(AppModel.self) private var app

    var body: some View {
        SheetPage(title: isDone ? "Ready to review" : "Pip’s on it") {
            if jobs.count == 1, let job = app.queue[jobs[0]] {
                single(job)
            } else {
                several
            }
            Button(isDone ? "Back to Studio" : "Keep working in Studio") { app.sheet = nil }.buttonStyle(.soft).padding(.top, 14)
        }
        .onChange(of: isDone, initial: true) {
            // One video that finished while the creator watched opens by itself.
            if isDone, jobs.count == 1, app.project(jobs[0]) != nil { app.leaveSheet { app.open(jobs[0]) } }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var isDone: Bool { jobs.allSatisfy { app.queue[$0] == nil } }

    @ViewBuilder private func single(_ job: ProcessingJob) -> some View {
        HStack(spacing: 14) {
            Image(job.failure == nil ? "TrimPipListening" : "TrimPipFace").resizable().scaledToFit().frame(width: 84, height: 84).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).trimType(.action).foregroundStyle(Palette.text)
                Text(job.failure?.words ?? "Keep TrimAI open. Leaving pauses the work, and it carries on when you’re back.")
                    .trimType(.small).foregroundStyle(Palette.dim)
            }
        }
        .padding(.bottom, 12)
        if let failure = job.failure {
            if failure.canRetry { Button("Try again") { app.retry(job.id) }.buttonStyle(.primary).padding(.bottom, 10) }
            Button("Remove this video") { app.cancel(job.id); app.sheet = nil }.buttonStyle(.textLink).frame(maxWidth: .infinity)
        } else {
            ListBox {
                if job.stage == .downloading { step("Downloading speech files, just this once", .downloading, job.stage) }
                step("Listening for your words", .listening, job.stage)
                step("Watching the quiet parts", .watching, job.stage)
                step("Making the first cut", .cutting, job.stage)
            }
            Button("Cancel this video") { app.cancel(job.id); app.sheet = nil }.buttonStyle(.textLink).frame(maxWidth: .infinity).padding(.top, 6)
        }
    }

    private func step(_ title: String, _ stage: ProcessingJob.Stage, _ now: ProcessingJob.Stage) -> some View {
        let order: [ProcessingJob.Stage] = [.waiting, .downloading, .listening, .watching, .cutting]
        let (mine, current) = (order.firstIndex(of: stage)!, order.firstIndex(of: now) ?? 0)
        return HStack(spacing: 12) {
            Group {
                if current > mine {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.onMint)
                } else if current == mine {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle").foregroundStyle(Palette.hairline)
                }
            }
            .frame(width: 26)
            Text(title).trimType(.bodyBold).foregroundStyle(current >= mine ? Palette.text : Palette.dim)
            Spacer()
        }
        .frame(minHeight: 48).rowLine()
        .accessibilityElement(children: .combine)
        .accessibilityValue(current > mine ? "Done" : current == mine ? "In progress" : "Not started")
    }

    private var several: some View {
        ListBox {
            ForEach(jobs, id: \.self) { id in
                if let job = app.queue[id] {
                    JobRow(job: job)
                } else if let project = app.project(id) {
                    ActionRow(project.title, detail: project.metaText, token: Token("sparkles", tint: .mint)) {
                        app.leaveSheet { app.open(id) }
                    }
                }
            }
        }
    }
}
