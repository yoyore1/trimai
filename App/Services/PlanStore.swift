import StoreKit
import SwiftUI
import TrimCore

/// The subscription, as the App Store reports it. Nothing is unlocked by the app's own guess.
@MainActor @Observable
final class PlanStore {
    enum Outcome: Equatable { case bought, pending, cancelled, failed }
    enum Shelf: Equatable { case loading, ready, unavailable }

    /// Minutes of footage, from the build settings. They change together with the product in App Store Connect.
    static let terms = PlanTerms(trialMinutes: setting("TrimTrialMinutes"), weeklyMinutes: setting("TrimWeeklyMinutes"),
                                 monthlyMinutes: setting("TrimMonthlyMinutes"))

    private static func setting(_ key: String) -> Int { Int(Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "") ?? 0 }

    private(set) var shelf = Shelf.loading
    private var products: [PlanLength: Product] = [:]
    /// The one they have picked on the offer. The month, until they say otherwise.
    var choice = PlanLength.month
    private(set) var plan: Plan
    /// Apple decides this, once per person.
    private(set) var canStartTrial = false
    /// The App Store's signed word that there's a plan, for our server. Nil without one.
    private(set) var proof: String?
    /// Waiting for a parent or the bank to approve.
    private(set) var isWaitingForApproval = false

    private let productIDs: [String]
    private let saved: StoredValue<Plan>
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var changes: Task<Void, Never>?

    init(storage: Storage, productID: String? = nil) {
        let all = ["TrimPlanWeekID", "TrimPlanProductID", "TrimPlanYearID"].compactMap { Bundle.main.object(forInfoDictionaryKey: $0) as? String }
        productIDs = productID.map { [$0] } ?? all.filter { !$0.isEmpty }
        saved = StoredValue(url: storage.root.appending(path: "plan.json"))
        // The last known plan covers being offline. Its end date still counts.
        plan = saved.load() ?? .none
    }

    deinit {
        updates?.cancel()
        changes?.cancel()
    }

    func start() async {
        updates = updates ?? Task { [weak self] in
            for await change in Transaction.updates {
                if case .verified(let transaction) = change { await transaction.finish() }
                await self?.refresh()
            }
        }
        // Cancelling, running out and refunds don't count as a purchase, so they arrive separately.
        changes = changes ?? Task { [weak self] in
            for await _ in Product.SubscriptionInfo.Status.updates { await self?.refresh() }
        }
        await refresh()
    }

    func refresh() async {
        if products.count < productIDs.count {
            for product in (try? await Product.products(for: productIDs)) ?? [] {
                if let length = Self.length(of: product) { products[length] = product }
            }
            shelf = products.isEmpty ? .unavailable : .ready
            if products[choice] == nil, let first = choices.first { choice = first }
        }
        // They are all in one group, so any of them knows about the plan and the trial.
        guard let subscription = product?.subscription else { return }
        let isNew = await subscription.isEligibleForIntroOffer
        canStartTrial = isNew && products.values.contains { Self.hasTrial($0) }
        guard let statuses = try? await subscription.status else { return }
        let found = statuses.compactMap { status in
            let bought = products.first { $0.value.id == status.transaction.unsafePayloadValue.productID }?.key
            return Self.plan(from: status, length: bought)
        }
        plan = found.first { $0.isUsable(at: Date()) } ?? found.first ?? .none
        if plan.isUsable(at: Date()) { isWaitingForApproval = false }
        proof = statuses.first { Self.plan(from: $0, length: nil)?.isUsable(at: Date()) == true }?.transaction.jwsRepresentation
        try? saved.save(plan)
    }

    func buy() async -> Outcome {
        guard let product else { return .failed }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refresh()
                return .bought
            case .success(.unverified): return .failed
            case .userCancelled: return .cancelled
            case .pending:
                isWaitingForApproval = true
                return .pending
            @unknown default: return .failed
            }
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            return .failed
        }
    }

    /// True when a plan was found.
    func restore() async -> Bool {
        try? await AppStore.sync()
        await refresh()
        return plan.isUsable(at: Date())
    }

    private nonisolated static func plan(from status: Product.SubscriptionInfo.Status, length: PlanLength?) -> Plan? {
        guard case .verified(let transaction) = status.transaction, case .verified(let renewal) = status.renewalInfo else { return nil }
        let isTrial = if #available(iOS 17.2, *) { transaction.offer?.type == .introductory } else { transaction.offerType == .introductory }
        func plan(_ status: Plan.Status, until end: Date?) -> Plan {
            Plan(status: status, isTrial: isTrial, length: length, periodStart: transaction.purchaseDate, periodEnd: end)
        }
        switch status.state {
        case .subscribed: return plan(renewal.willAutoRenew ? .active : .cancelled, until: transaction.expirationDate)
        case .inGracePeriod: return plan(.gracePeriod, until: renewal.gracePeriodExpirationDate)
        case .inBillingRetryPeriod: return plan(.paymentFailed, until: transaction.expirationDate)
        case .revoked: return plan(.refunded, until: transaction.revocationDate)
        default: return plan(.expired, until: transaction.expirationDate)
        }
    }

    // MARK: Words for the offer

    /// What there is to choose from, shortest first.
    var choices: [PlanLength] { PlanLength.allCases.filter { products[$0] != nil } }
    private var product: Product? { products[choice] }

    var price: String? { price(of: choice) }
    func price(of length: PlanLength) -> String? { products[length]?.displayPrice }

    /// "$9.99 a month".
    func rate(of length: PlanLength) -> String? { price(of: length).map { "\($0) a \(length.rawValue)" } }

    /// How much less a year costs than twelve months, rounded down. Nil when it isn't less.
    var yearSaving: Int? {
        guard let year = products[.year]?.price, let month = products[.month]?.price, month > 0 else { return nil }
        let share = Int(((1 - year / (month * 12)) * 100 as NSDecimalNumber).doubleValue)
        return share > 0 ? share : nil
    }

    private nonisolated static func length(of product: Product) -> PlanLength? {
        guard let period = product.subscription?.subscriptionPeriod else { return nil }
        return switch (period.unit, period.value) {
        case (.week, 1), (.day, 7): .week
        case (.month, 1): .month
        case (.year, 1), (.month, 12): .year
        default: nil
        }
    }

    private nonisolated static func hasTrial(_ product: Product) -> Bool { product.subscription?.introductoryOffer?.paymentMode == .freeTrial }

    /// For the one they picked.
    var trialDays: Int? { trialDays(of: choice) }

    func trialDays(of length: PlanLength) -> Int? {
        guard canStartTrial, let product = products[length], Self.hasTrial(product), let offer = product.subscription?.introductoryOffer else { return nil }
        let days = switch offer.period.unit {
        case .day: 1
        case .week: 7
        case .month: 30
        default: 365
        }
        return days * offer.period.value * offer.periodCount
    }
}
