import AVFoundation
import TrimCore

/// Watches and listens to new footage, then hands what it measured to the edit engine for a first cut.
public struct FootageAnalyst: Sendable {
    public enum Stage: Sendable { case downloading, listening, watching, cutting }

    private let listener: any Listening

    public init(listener: any Listening = DeviceListener()) { self.listener = listener }

    /// With a picker, it chooses which lines stay. Our own rules do it when there is none, or when it doesn't answer.
    public func project(for job: ProcessingJob, originals: @Sendable (SourceAsset) -> URL, locale: Locale = .current,
                        picker: (any LinePicking)? = nil,
                        onStage: @Sendable (Stage) async -> Void = { _ in }) async throws -> ProjectDocument {
        TestNotes.clear()
        TestNotes.add("Reading “\(job.title)”, \(job.clips.count) clip(s)")
        var evidence: [ClipEvidence] = []
        for clip in job.clips { evidence.append(try await self.evidence(for: clip, url: originals(clip.asset), locale, onStage)) }
        await onStage(.cutting)
        try Task.checkCancellation()
        let choice = try await choice(for: evidence, picker)
        let cut = try FirstCutBuilder.build(evidence, script: job.script, style: job.style, brief: job.brief, choice: choice)
        var project = try ProjectDocument(id: job.id, title: job.title, material: cut.material, firstCut: cut.state, createdAt: job.createdAt, language: job.language)
        // The same recording can't be in a project twice.
        for hook in job.hooks ?? [] where project.material.asset(hook.asset.id) == nil {
            try project.addHook(hook.asset, segments: try await self.hook(hook.asset, url: originals(hook.asset), locale: locale, picker: picker))
        }
        return project
    }

    private func choice(for evidence: [ClipEvidence], _ picker: (any LinePicking)?) async throws -> LineChoice? {
        guard let picker else { return nil }
        let lines = FirstCutBuilder.lines(in: evidence)
        let choice = lines.count > 1 ? await picker.choice(for: lines) : nil
        try Task.checkCancellation()
        return choice
    }

    /// Another first line, cut the same way as a whole video: dead air, long pauses, false starts and extra tries go.
    public func hook(_ asset: SourceAsset, url: URL, locale: Locale = .current, picker: (any LinePicking)? = nil) async throws -> [SourceSegment] {
        let evidence = [try await evidence(for: JobClip(asset: asset), url: url, locale, { _ in })]
        let cut = try FirstCutBuilder.build(evidence, choice: try await choice(for: evidence, picker))
        return cut.hook
    }

    /// The new lines in a short extra recording, ready to drop into a project that already exists.
    public func pickup(_ asset: SourceAsset, url: URL, locale: Locale = .current) async throws -> [SourceSegment] {
        // A pickup joins a video that has already started, so it needs no quiet moment of its own.
        var tuning = CutTuning()
        tuning.openingLead = .zero
        let cut = try FirstCutBuilder.build([await evidence(for: JobClip(asset: asset), url: url, locale, { _ in })], tuning: tuning)
        let kept = Set(cut.state.timeline(in: cut.material).segmentIDs)
        let lines = cut.material.segments.filter { kept.contains($0.id) && $0.kind != .silence }.map { line in
            // A line that followed one of the pickup's own takes stands on its own here.
            SourceSegment(id: line.id, assetID: line.assetID, range: line.range, kind: line.kind, title: line.title, words: line.words)
        }
        if !lines.isEmpty { return lines }
        return [SourceSegment(id: SegmentID("\(asset.id)-s1"), assetID: asset.id, range: MediaRange(start: .zero, end: asset.duration),
                              kind: .action, title: "New shot")]
    }

    private func evidence(for clip: JobClip, url: URL, _ locale: Locale,
                          _ onStage: @Sendable (Stage) async -> Void) async throws -> ClipEvidence {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ImportError.missing }
        let length = String(format: "%.2f", clip.selection.duration.seconds)
        let sound = clip.asset.hasAudio ? "with sound" : "no sound"
        TestNotes.add("Clip \(clip.asset.id): \(length) s, \(sound)")
        guard clip.asset.hasAudio else {
            return ClipEvidence(asset: clip.asset, selection: clip.selection, words: [], marks: clip.marks)
        }
        await listener.prepare(for: locale) { await onStage(.downloading) }
        await onStage(.listening)
        let loudness = try await SoundReader.loudness(of: url)
        let began = Date()
        let words = try await words(in: url, selection: clip.selection, loudness: loudness, locale)
        let took = String(format: "%.1f", Date().timeIntervalSince(began))
        let found = words.map { "\($0.count) words" } ?? "no words it could use"
        TestNotes.add("  Listening took \(took) s and found \(found)")
        guard let words else {
            return ClipEvidence(asset: clip.asset, selection: clip.selection, words: nil, loudness: loudness, marks: clip.marks)
        }
        await onStage(.watching)
        // Ready before the cut opens, so the first play doesn't wait for it.
        _ = try? await VoiceCleaner.file(for: url)
        let gaps = FirstCutBuilder.gapsWorthWatching(words: words, selection: clip.selection, loudness: loudness)
        let motion = await MotionReader.samples(from: url, gaps: gaps, talking: Self.talking(words))
        return ClipEvidence(asset: clip.asset, selection: clip.selection, words: words, loudness: loudness, motion: motion,
                            marks: clip.marks)
    }

    /// Nil when speech recognition isn't possible here. The first cut then only trims long silences, and the app says so.
    private func words(in url: URL, selection: MediaRange, loudness: LoudnessTrack?, _ locale: Locale) async throws -> [HeardWord]? {
        var words: [HeardWord] = []
        for part in Self.stretches(of: selection, loudness: loudness) {
            try Task.checkCancellation()
            let recording = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: recording) }
            try await SoundReader.extract(url, range: part, to: recording)
            do {
                words += try await listener.words(in: recording, locale: locale).map { word in
                    HeardWord(text: word.text, range: MediaRange(start: part.start + word.range.start, end: part.start + word.range.end),
                              confidence: word.confidence)
                }
            } catch let error as ListeningError where error != .needsDownload {
                TestNotes.add("  Words couldn't be read (\(error)), so only long silences are cut")
                return nil
            }
        }
        // Times that can't be true would chop the clip into pieces. Cutting only its silences is the honest fallback.
        guard words.hasBelievableTiming else {
            TestNotes.add("  The times of these \(words.count) words can't be true, so only long silences are cut")
            return nil
        }
        return words
    }

    /// Splits a long clip in its quietest places, so no word is ever cut in two for the recogniser.
    static func stretches(of selection: MediaRange, loudness: LoudnessTrack?, longest: Double = 50) -> [MediaRange] {
        guard let loudness, selection.duration.seconds > longest else { return [selection] }
        let step = loudness.step.seconds
        var result: [MediaRange] = []
        var start = selection.start
        while (selection.end - start).seconds > longest {
            let low = Int((start.seconds + longest * 0.5) / step)
            let high = min(loudness.decibels.count - 10, Int((start.seconds + longest) / step))
            guard low < high else { break }
            // The quietest 200 milliseconds, not the quietest instant.
            let quietest = (low..<high).min { a, b in
                loudness.decibels[a..<(a + 10)].reduce(0, +) < loudness.decibels[b..<(b + 10)].reduce(0, +)
            } ?? high
            let end = MediaTime(rounding: (Double(quietest) + 5) * step)
            result.append(MediaRange(start: start, end: end))
            start = end
        }
        result.append(MediaRange(start: start, end: selection.end))
        return result
    }

    private static func talking(_ words: [HeardWord]) -> [MediaRange] {
        words.reduce(into: []) { ranges, word in
            if let last = ranges.last, word.range.start - last.end < .milliseconds(400), (word.range.end - last.start).seconds < 2 {
                ranges[ranges.count - 1] = MediaRange(start: last.start, end: word.range.end)
            } else {
                ranges.append(word.range)
            }
        }.filter { $0.duration.seconds > 0.6 }
    }
}
