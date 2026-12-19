import StoreKit
import SwiftUI
import TrimCore

/// What the plan is, what's used and how to change it. Cancelling and refunds happen in Apple's own screens.
struct PlanScreen: View {
    @Environment(AppModel.self) private var app
    @State private var isManaging = false
    @State private var isRestoring = false
    @State private var message: String?

    var body: some View {
        Page("Your plan") {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("TrimAI Pro").trimType(.sheet)
                    Spacer()
                    Chip(text: app.planTag)
                }
                Text(status).trimType(.body).foregroundStyle(Color(hex: 0xE0DCDA)).lineSpacing(2).accessibilityIdentifier("plan-status")
                if let use = app.minutesUsed {
                    Meter(share: use.used / use.limit, track: .white.opacity(0.19)).padding(.top, 5)
                    Text(app.minutesText).trimType(.small).foregroundStyle(Color(hex: 0xE0DCDA))
                }
            }
            .foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x222126), in: .rect(cornerRadius: 24, style: .continuous))

            if let message { Notice(text: message, tone: .calm).padding(.top, 12) }
            if app.checksPlan, !isUsable, app.plans.plan.status != .paymentFailed {
                Button(app.plans.canStartTrial ? "See the free trial" : "See the plan") { app.askForPlan {} }.buttonStyle(.primary).padding(.top, 14)
            }
            ListBox {
                if app.plans.plan.status != .none {
                    ActionRow(app.plans.plan.status == .paymentFailed ? "Fix the payment" : "Change or cancel", detail: "Opens your Apple Account",
                              token: Token("creditcard"), symbol: "arrow.up.right") { isManaging = true }
                }
                ActionRow("Restore purchases", detail: isRestoring ? "Checking with the App Store…" : "If you already have a plan", token: Token("arrow.clockwise"), action: restore)
                    .disabled(isRestoring)
            }
            .padding(.top, 14)
            SectionTitle("What counts as a minute")
            CountsText()
            Text("Finished projects and saved videos stay yours, with or without a plan.").trimType(.body).foregroundStyle(Palette.text).padding(.top, 14)
            PlanLinks().padding(.top, 8)
        }
        .manageSubscriptionsSheet(isPresented: $isManaging)
        .onChange(of: isManaging) { if !isManaging { Task { await app.plans.refresh() } } }
        .task { await app.plans.refresh() }
    }

    private var isUsable: Bool { app.plans.plan.isUsable(at: Date()) }

    private var status: String {
        guard app.checksPlan else { return "This test build has nothing to sell, so plan checks are off." }
        let plan = app.plans.plan
        let end = plan.periodEnd?.formatted(.dateTime.day().month(.wide)) ?? "soon"
        let rate = app.plans.price.map { "\($0) a \(app.plans.period ?? "month")" }
        switch plan.status {
        case .none: return "You don’t have a plan yet."
        case .active where !isUsable: return "Connect to the internet so the App Store can confirm your plan."
        case .active where plan.isTrial: return rate.map { "Your free trial ends \(end). After that it’s \($0)." } ?? "Your free trial ends \(end)."
        case .active: return rate.map { "Renews \(end) for \($0)." } ?? "Renews \(end)."
        case .cancelled: return isUsable ? "Ends \(end). It won’t renew." : "Your plan ended \(end)."
        case .gracePeriod: return "Apple couldn’t take the last payment and is trying again. You can keep working."
        case .paymentFailed: return "Apple couldn’t take the last payment. Update it to make new cuts."
        case .expired: return "Your plan ended \(end)."
        case .refunded: return "This plan was refunded."
        }
    }

    private func restore() {
        (isRestoring, message) = (true, nil)
        Task {
            message = await app.plans.restore() ? "Your plan is back." : "No plan was found for this Apple Account."
            isRestoring = false
        }
    }
}
