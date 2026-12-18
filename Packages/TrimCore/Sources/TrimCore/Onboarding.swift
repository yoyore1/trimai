import Foundation

public enum FilmType: String, Codable, Sendable, CaseIterable { case ugc, talking, howTo, business, mix }
public enum EditingPain: String, Codable, Sendable, CaseIterable { case deadAir, bestTake, lines, brief }

public enum OnboardingStep: String, Codable, Sendable, CaseIterable {
    case opener, reveal, film, pain, workload, week, savings, year, proof, offer
}

/// Where a new creator is in the first run. It is saved after every step, so closing the app loses nothing.
public struct OnboardingProgress: Hashable, Codable, Sendable {
    public enum Start: String, Codable, Sendable { case choose, record }

    public private(set) var step = OnboardingStep.opener
    public private(set) var isFinished = false
    /// The creator went straight to their own footage. The offer waits until their job needs it.
    public private(set) var start: Start?
    public private(set) var film: FilmType?
    public private(set) var pain: EditingPain?
    /// Nil until the creator accepts numbers. Suggested values are never treated as theirs.
    public private(set) var estimate: EditingEstimate?
    /// They have already tried an edit, so the year reveal leads straight to the offer.
    public private(set) var hasTriedSample = false
    private var trail: [OnboardingStep] = []

    public init() {}

    /// Dead air is the proof to show when the question was skipped.
    public var proof: EditingPain { pain ?? .deadAir }
    public var canGoBack: Bool { !trail.isEmpty && !isFinished }

    /// How far along the questions are, for the segmented bar.
    public var questionNumber: Int? {
        switch step {
        case .film: 1
        case .pain: 2
        case .workload: 3
        default: nil
        }
    }

    public mutating func choose(film: FilmType) {
        self.film = film
        if step == .film { go(to: .pain) }
    }

    public mutating func choose(pain: EditingPain) {
        // A different problem deserves its own demonstration.
        if pain != self.pain { hasTriedSample = false }
        self.pain = pain
        if step == .pain { go(to: .workload) }
    }

    public mutating func accept(_ estimate: EditingEstimate) {
        self.estimate = estimate
        if step == .workload { go(to: .week) }
    }

    public mutating func finishedSample() {
        hasTriedSample = true
        if step == .proof { go(to: .offer) }
    }

    public mutating func next() {
        switch step {
        case .opener: go(to: .reveal)
        case .reveal: go(to: .film)
        case .film: go(to: .pain)
        case .pain: go(to: .workload)
        case .workload: go(to: estimate == nil ? afterNumbers : .week)
        case .week: go(to: .savings)
        case .savings: go(to: estimate?.hasSaving == true ? .year : afterNumbers)
        case .year: go(to: afterNumbers)
        case .proof: go(to: .offer)
        case .offer: finish()
        }
    }

    public mutating func skip() {
        switch step {
        case .workload:
            estimate = nil
            go(to: afterNumbers)
        case .week, .savings, .year: go(to: afterNumbers)
        default: next()
        }
    }

    public mutating func back() {
        guard canGoBack, let last = trail.popLast() else { return }
        step = last
    }

    /// Straight to a real project from the first screen.
    public mutating func start(_ start: Start) {
        self.start = start
        finish()
    }

    public mutating func finish() { isFinished = true }

    private var afterNumbers: OnboardingStep { hasTriedSample ? .offer : .proof }

    private mutating func go(to next: OnboardingStep) {
        trail.append(step)
        step = next
    }
}
