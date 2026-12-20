import StoreKit
import StoreKitTest
import Testing
import TrimCore
import TrimMedia
@testable import TrimAI

private final class BundleMark {}

/// Every state a subscription can be in, against Apple's own test store. No real purchase or price is involved.
@Suite("Plans and minutes", .serialized, .timeLimit(.minutes(1))) @MainActor struct PlanTests {
    private let store: SKTestSession
    private let library = TestLibrary()
    private let product = "com.example.trimai.monthly"

    init() throws {
        let file = try #require(Bundle(for: BundleMark.self).url(forResource: "Plan", withExtension: "storekit"))
        store = try SKTestSession(contentsOf: file)
        store.resetToDefaultState()
        store.clearTransactions()
        store.disableDialogs = true
    }

    private func open() async -> PlanStore {
        let plans = PlanStore(storage: library.storage)
        await plans.start()
        return plans
    }

    @Test func someoneNewIsOfferedTheTrial() async throws {
        let plans = await open()
        #expect(plans.shelf == .ready && plans.plan == .none)
        #expect(plans.choices == [.week, .month, .year] && plans.choice == .month)
        #expect(plans.price == "$9.99" && plans.rate(of: .year) == "$79.99 a year" && plans.yearSaving == 33)
        // Only the month comes with a trial.
        #expect(plans.trialDays(of: .week) == nil && plans.trialDays(of: .year) == nil)
        #expect(plans.canStartTrial && plans.trialDays == 3)
    }

    @Test func startingTheTrialOpensItsMinutes() async throws {
        let plans = await open()
        #expect(await plans.buy() == .bought)
        #expect(plans.plan.status == .active && plans.plan.isTrial)
        #expect(plans.plan.allowance(PlanStore.terms, at: Date())?.limit == .seconds(Int64(PlanStore.terms.trialMinutes) * 60))
        #expect(!plans.canStartTrial)
    }

    @Test func aCancelledPlanRunsToItsEnd() async throws {
        let plans = await open()
        #expect(await plans.buy() == .bought)
        let transaction = try #require(store.allTransactions().first)
        try store.disableAutoRenewForTransaction(identifier: transaction.identifier)
        try await eventually("Cancelling never arrived") { plans.plan.status == .cancelled }
        #expect(plans.plan.isUsable(at: Date()))
    }

    @Test func anExpiredPlanCantStartAnotherTrial() async throws {
        let plans = await open()
        #expect(await plans.buy() == .bought)
        try store.expireSubscription(productIdentifier: product)
        try await eventually("The plan never ended") { plans.plan.status == .expired }
        #expect(!plans.plan.isUsable(at: Date()))
        #expect(!plans.canStartTrial && plans.trialDays == nil && plans.shelf == .ready)
    }

    @Test func aPlanIsFoundAgainOnANewPhone() async throws {
        #expect(await open().buy() == .bought)
        let newPhone = PlanStore(storage: TestLibrary().storage)
        #expect(newPhone.plan == .none)
        #expect(await newPhone.restore())
        #expect(newPhone.plan.status == .active)
    }

    @Test func restoringWithNothingBoughtSaysSo() async throws {
        #expect(await open().restore() == false)
    }

    @Test func aPurchaseThatNeedsApprovalOpensOnceApproved() async throws {
        store.askToBuyEnabled = true
        let plans = await open()
        #expect(await plans.buy() == .pending)
        #expect(plans.isWaitingForApproval && !plans.plan.isUsable(at: Date()))
        let waiting = try #require(store.allTransactions().first)
        try store.approveAskToBuyTransaction(identifier: waiting.identifier)
        try await eventually("Approval didn’t open the plan") { plans.plan.isUsable(at: Date()) }
        #expect(!plans.isWaitingForApproval)
    }

    @Test func aFailedPurchaseChangesNothing() async throws {
        let plans = await open()
        try await store.setSimulatedError(.generic(.unknown), forAPI: .purchase)
        #expect(await plans.buy() == .failed)
        #expect(plans.plan == .none)
    }

    @Test func anUnreachableStoreShowsNoPrice() async throws {
        try await store.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        let plans = await open()
        #expect(plans.shelf == .unavailable && plans.price == nil && !plans.canStartTrial)
        try await store.setSimulatedError(nil, forAPI: .loadProducts)
        await plans.refresh()
        #expect(plans.shelf == .ready)
    }

    @Test func aRefundClosesThePlan() async throws {
        let plans = await open()
        #expect(await plans.buy() == .bought)
        let transaction = try #require(store.allTransactions().first)
        try store.refundTransaction(identifier: transaction.identifier)
        try await eventually("The refund never arrived") { !plans.plan.isUsable(at: Date()) }
    }

    @Test func aWeekAndAYearHaveTheirOwnMinutes() async throws {
        let plans = await open()
        for (length, minutes) in [(PlanLength.week, PlanStore.terms.weeklyMinutes), (.year, PlanStore.terms.monthlyMinutes)] {
            store.clearTransactions()
            plans.choice = length
            #expect(await plans.buy() == .bought)
            try await eventually("The \(length.rawValue) didn’t open") { plans.plan.length == length && plans.plan.isUsable(at: Date()) }
            #expect(!plans.plan.isTrial)
            #expect(plans.plan.allowance(PlanStore.terms, at: Date())?.limit == .seconds(Int64(minutes) * 60))
        }
    }

    // MARK: Minutes

    private func openApp() async -> AppModel {
        await library.open(listener: ScriptedListener(lines: [("Watch what this does", 1000, 2500), ("And that is the whole trick.", 5000, 7000)]), productID: nil)
    }

    @Test func noWorkStartsWithoutAPlan() async throws {
        let app = await openApp()
        try await app.addToDraft(TestClip.make(seconds: 9, tones: [1...2.5, 5...7]), origin: .imported)
        #expect(app.blocker(for: app.draft.spans) == .needsPlan)
        #expect(throws: UsageError.needsPlan) { try app.startCutting() }
        #expect(app.queue.jobs.isEmpty && app.draft.clips.count == 1 && app.ledger.entries.isEmpty)
    }

    @Test func theSameFootageIsOnlyCountedOnce() async throws {
        let app = await openApp()
        #expect(await app.plans.buy() == .bought)
        let full = try #require(app.timeLeft)
        let clip = try await TestClip.make(seconds: 9, tones: [1...2.5, 5...7])
        for _ in 1...2 {
            try await app.addToDraft(clip, origin: .imported)
            let count = app.projects.count
            try app.startCutting()
            try await eventually("The first cut never arrived") { app.projects.count == count + 1 }
        }
        #expect(app.timeLeft == full - .seconds(9))
    }

    @Test func aFailedJobGivesItsMinutesBack() async throws {
        let app = await openApp()
        #expect(await app.plans.buy() == .bought)
        let full = try #require(app.timeLeft)
        try await app.addToDraft(TestClip.make(seconds: 9, tones: [1...2.5, 5...7]), origin: .imported)
        let asset = app.draft.clips[0].job.asset
        let original = app.original(asset)
        let aside = original.deletingPathExtension().appendingPathExtension("aside")
        try FileManager.default.moveItem(at: original, to: aside)
        try app.startCutting()
        #expect(app.timeLeft == full - .seconds(9))
        try await eventually("The job didn’t fail") { app.queue.jobs.first?.failure != nil }
        #expect(app.timeLeft == full)

        // Trying again works once the clip is back, and it counts once.
        try FileManager.default.moveItem(at: aside, to: original)
        app.retry(app.queue.jobs[0].id)
        try await eventually("The second try didn’t finish") { app.projects.count == 1 }
        #expect(app.timeLeft == full - .seconds(9))
    }

    @Test func tooMuchFootageIsStoppedBeforeAnyWork() async throws {
        let app = await openApp()
        #expect(await app.plans.buy() == .bought)
        let long = SourceSpan(fingerprint: "long", range: MediaRange(start: .zero, end: .seconds(60 * 60)))
        guard case .notEnough(let needed, let left) = app.blocker(for: [long]) else { Issue.record("An hour fit into the trial"); return }
        #expect(needed == .seconds(3600) && left == .seconds(Int64(PlanStore.terms.trialMinutes) * 60))
    }
}
