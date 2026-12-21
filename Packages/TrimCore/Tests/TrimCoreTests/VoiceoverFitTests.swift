import Testing
@testable import TrimCore

@Suite("Footage for a voiceover") struct VoiceoverFitTests {
    func seconds(_ from: Double, _ to: Double) -> MediaRange { MediaRange(start: MediaTime(rounding: from), end: MediaTime(rounding: to)) }

    @Test func aFewStrayWordsDoNotMakeItTalking() throws {
        var take = Take()
        take.say("um", then: 4000)
        take.say("okay", then: 6000)
        let cut = try FirstCutBuilder.build([take.evidence()])
        #expect(cut.heard.isEmpty)
        #expect(cut.timeline.duration >= take.duration - .seconds(1))
        #expect(cut.state.isQuiet(in: cut.material))
        #expect(try cut.project().openReviewItems.isEmpty)
    }

    @Test func thePhoneGrabAndAStillStretchGo() throws {
        let clip = SourceAsset(id: "bottle", fileName: "bottle.mov", duration: .seconds(20), hasAudio: true)
        // Shaking while the recording starts, hands busy, then six seconds of nothing, then busy again.
        var motion = [MotionSample(range: seconds(0, 0.5), amount: 0.3), MotionSample(range: seconds(0.5, 1), amount: 0.25)]
        motion += stride(from: 1.0, to: 8, by: 0.5).map { MotionSample(range: seconds($0, $0 + 0.5), amount: 0.03) }
        motion += stride(from: 8.0, to: 14, by: 0.5).map { MotionSample(range: seconds($0, $0 + 0.5), amount: 0.001) }
        motion += stride(from: 14.0, to: 20, by: 0.5).map { MotionSample(range: seconds($0, $0 + 0.5), amount: 0.03) }
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: clip, words: [], motion: motion)])
        let timeline = cut.timeline
        #expect(timeline.clips.first?.source.start == .seconds(1))
        // Most of the still stretch is gone, half a second stays on each side.
        #expect(timeline.duration < .seconds(15) && timeline.duration > .seconds(13))
        #expect(timeline.sourceTime(at: .seconds(7))?.time == .seconds(8))
    }

    @Test func aSoundCanSkipPartsOfItsFile() {
        let file = Insert.File(name: "voice.m4a", duration: .seconds(10))
        let sound = AddedSound(title: "Voiceover", kind: .voiceover, file: file, from: .seconds(1), length: .seconds(5),
                               skips: [seconds(3, 5), seconds(6, 6.5)])
        #expect(sound.played == [seconds(1, 3), seconds(5, 6), seconds(6.5, 8.5)])
        let placed = Placed(item: sound, range: seconds(2, 7))
        let parts = placed.parts(talking: [])
        #expect(parts.map(\.range) == [seconds(2, 4), seconds(4, 5), seconds(5, 7)])
        #expect(parts.map(\.from) == [.seconds(1), .seconds(5), MediaTime(rounding: 6.5)])
        #expect(parts.allSatisfy { $0.levels.first?.level == 0 && $0.levels.last?.level == 0 })
    }

    @Test func aVoiceoverLosesItsLongPausesAndRetakes() throws {
        var voice = Take()
        voice.say("This bottle keeps", then: 1500)
        voice.say("This bottle keeps water cold all day.", then: 3000)
        voice.say("And the lid never leaks.", then: 500)
        let recording = MediaRange(start: .zero, end: voice.duration)
        let cut = try #require(VoiceoverCut.make(words: voice.words, loudness: nil, recording: recording, pace: .natural))
        #expect(cut.length < voice.duration - .seconds(4))
        #expect(cut.sentenceEnds.count == 2)
        #expect(!cut.skips.isEmpty)
    }

    @Test func clipsChangeWhereASentenceEnds() throws {
        let clips = ["a", "b", "c"].map { SourceAsset(id: AssetID($0), fileName: "\($0).mov", duration: .seconds(12), hasAudio: true) }
        let cut = try FirstCutBuilder.build(clips.map { ClipEvidence(asset: $0, words: []) })
        let before = cut.timeline
        #expect(cut.state.isQuiet(in: cut.material))
        let voice = VoiceoverCut(kept: [seconds(0, 15)], sentenceEnds: [4, 7.5, 11, 15].map { MediaTime(rounding: $0) })
        let sound = AddedSound(title: "Voiceover", kind: .voiceover, file: Insert.File(name: "v.m4a", duration: .seconds(15)), length: .seconds(15))
        let laid = VoiceoverFit.lay(voice, as: sound, start: .zero, fitsPicture: true, state: cut.state, material: cut.material)
        let after = try cut.state.applying(laid.operations, origin: .creator, material: cut.material).timeline(in: cut.material)
        #expect(!laid.runsLonger && laid.clipsFitted == 3)
        #expect(after.duration < before.duration && after.duration >= .seconds(15))
        let changes = after.joins.filter { join in
            after.clip(for: join.before)?.assetID != after.clip(for: join.after)?.assetID
        }.map(\.time)
        #expect(changes.count == 2)
        #expect(changes.allSatisfy { change in voice.sentenceEnds.contains(change) })
    }

    @Test func talkingFootageOnlyGetsTheVoice() throws {
        let voice = VoiceoverCut(kept: [seconds(0.5, 2), seconds(3, 4)], sentenceEnds: [.seconds(2)])
        var take = Take()
        take.say("hello there friends", then: 500)
        let cut = try FirstCutBuilder.build([take.evidence()])
        let sound = AddedSound(title: "Voiceover", kind: .voiceover, file: Insert.File(name: "v.m4a", duration: .seconds(5)), length: .seconds(5))
        let laid = VoiceoverFit.lay(voice, as: sound, start: .zero, fitsPicture: false, state: cut.state, material: cut.material)
        #expect(laid.operations.count == 1)
        guard case .setAddedSound(let placed) = laid.operations[0] else { Issue.record("no sound"); return }
        #expect(placed.from == .milliseconds(500) && placed.length == MediaTime(rounding: 2.5) && placed.skips == [seconds(2, 3)])
    }
}
