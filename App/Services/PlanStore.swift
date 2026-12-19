import StoreKit
import SwiftUI
import TrimCore

/// The subscription, as the App Store reports it. Nothing is unlocked by the app's own guess.
@MainActor @Observable
final class PlanStore {
    enum Outcome: Equatable { case bought, pending, cancelled, failed }
    enum Shelf: Equatable { case loading, ready, unavailable }

    /// Minutes of footage, from the build settings. They change together with the product in App Store Connect.
    static let terms = PlanTerms(trialMinutes: setting("TrimTrialMinutes"), monthlyMinutes: setting("TrimMonthlyMinutes"))

    private static func setting(_ key: String) -> Int { Int(Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "") ?? 0 }

    private(set) var shelf = Shelf.loading
    private(set) var product: Product?
    private(set) var plan: Plan
    /// Apple decides this, once per person.
    private(set) var canStartTrial = false
    /// Waiting for a parent or the bank to approve.
    private(set) var isWaitingForApproval = false

    private let productID: String
    private let saved: StoredValue<Plan>
    @ObservationIgnored private var updates: Task<Void, Never>?

    init(storage: Storage, productID: String? = nil) {
        self.productID = productID ?? Bundle.main.object(forInfoDictionaryKey: "TrimPlanProductID") as? String ?? ""
        saved = StoredValue(url: storage.root.appending(path: "plan.json"))
        // The last known plan covers being offline. Its end date still counts.
        plan = saved.load() ?? .none
    }

    deinit { updates?.cancel() }

    func start() async {
        updates = updates ?? Task { [weak self] in
            for await change in Transaction.updates {
                if case .verified(let transaction) = change { await transaction.finish() }
                await self?.refresh()
            }
        }
        await refresh()
    }

    func refresh() async {
        if product == nil {
            product = try? await Product.products(for: [productID]).first
            shelf = product == nil ? .unavailable : .ready
        }
        guard let subscription = product?.subscription else { return }
        if subscription.introductoryOffer?.paymentMode == .freeTrial {
            canStartTrial = await subscription.isEligibleForIntroOffer
        } else {
            canStartTrial = false
        }
        guard let statuses = try? await subscription.status else { return }
        let found = statuses.compactMap(Self.plan(from:))
        plan = found.first { $0.isUsable(at: Date()) } ?? found.first ?? .none
        if plan.isUsable(at: Date()) { isWaitingForApproval = false }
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

    nonisolated static func plan(from status: Product.SubscriptionInfo.Status) -> Plan? {
        guard case .verified(let transaction) = status.transaction, case .verified(let renewal) = status.renewalInfo else { return nil }
        let isTrial = if #available(iOS 17.2, *) { transaction.offer?.type == .introductory } else { transaction.offerType == .introductory }
        func plan(_ status: Plan.Status, until end: Date?) -> Plan {
            Plan(status: status, isTrial: isTrial, periodStart: transaction.purchaseDate, periodEnd: end)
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

    var price: String? { product?.displayPrice }

    /// "month", for "$9.99 a month".
    var period: String? {
        guard let period = product?.subscription?.subscriptionPeriod else { return nil }
        let unit = switch period.unit {
        case .day: "day"
        case .week: "week"
        case .month: "month"
        case .year: "year"
        @unknown default: "period"
        }
        return period.value == 1 ? unit : "\(period.value) \(unit)s"
    }

    var trialDays: Int? {
        guard canStartTrial, let offer = product?.subscription?.introductoryOffer else { return nil }
        let days = switch offer.period.unit {
        case .day: 1
        case .week: 7
        case .month: 30
        default: 365
        }
        return days * offer.period.value * offer.periodCount
    }
}
