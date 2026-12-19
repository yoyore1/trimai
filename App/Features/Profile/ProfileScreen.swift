import SwiftUI
import TrimCore

struct ProfileScreen: View {
    @Environment(AppModel.self) private var app
    @State private var isEditing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Profile").trimType(.screen).foregroundStyle(Palette.text).titleSizeLimit().accessibilityAddTraits(.isHeader)
                    Spacer()
                    CircleButton(symbol: "gearshape", label: "Preferences") { app.path.append(.preferences) }
                }
                .frame(minHeight: 64)
                person.padding(.top, 6)
                PlanCard().padding(.top, 20)
                SectionTitle("Your studio")
                ListBox {
                    ActionRow("Preferences", token: Token("slider.horizontal.3")) { app.path.append(.preferences) }
                    ActionRow("Saved videos", detail: saved == 0 ? nil : TimeText.count(saved, "video"), token: Token("film.stack")) { app.path.append(.saves) }
                    ActionRow("Storage and recordings", token: Token("internaldrive")) { app.path.append(.storage) }
                    ActionRow("Help and privacy", token: Token("questionmark.circle")) { app.path.append(.help) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 121)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $isEditing) { PersonSheet() }
    }

    private var saved: Int { app.projects.reduce(0) { $0 + $1.exports.count } }

    private var person: some View {
        let preferences = app.preferences
        return Button { isEditing = true } label: {
            HStack(spacing: 15) {
                Group {
                    if preferences.initials.isEmpty { Image(systemName: "person.fill").font(.system(size: 26)) }
                    else { Text(preferences.initials).trimType(.section, size: 23) }
                }
                .foregroundStyle(Palette.ink).frame(width: 66, height: 66)
                .background(LinearGradient(colors: [Color(hex: 0xFFE6AF), Color(hex: 0xFFA171)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preferences.name.isEmpty ? "Add your name" : preferences.name).trimType(.section).foregroundStyle(Palette.text)
                    Text(preferences.handle.isEmpty ? "And a handle for your file names" : handleText).trimType(.small).foregroundStyle(Palette.dim)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "pencil").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.dim).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press).titleSizeLimit().accessibilityHint("Edits your name and handle")
    }

    private var handleText: String {
        let place = app.preferences.platform
        return place == .other ? "@\(app.preferences.handle)" : "@\(app.preferences.handle) · \(place.rawValue)"
    }
}

/// What the plan covers and how much of it is used. The numbers come from the App Store and the minutes ledger.
struct PlanCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.path.append(.plan) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("TrimAI Pro").trimType(.action, size: 19)
                    Spacer()
                    Chip(text: app.planTag)
                }
                if let use = app.minutesUsed {
                    Meter(share: use.used / use.limit, track: .white.opacity(0.19))
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(app.minutesText).trimType(.small).foregroundStyle(Color(hex: 0xE0DCDA)).multilineTextAlignment(.leading)
                    Spacer()
                    Text(app.plans.plan.isUsable(at: Date()) ? "Manage" : "See plan").trimType(.smallBold)
                }
            }
            .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 18)
            .background(Color(hex: 0x222126), in: .rect(cornerRadius: 21, style: .continuous))
        }
        .buttonStyle(.press).accessibilityIdentifier("plan-card")
    }
}

extension AppModel {
    var planTag: String {
        guard checksPlan else { return "Test build" }
        let plan = plans.plan
        return switch plan.status {
        case _ where !plan.isUsable(at: Date()): plan.status == .paymentFailed ? "Payment problem" : "No plan"
        case .cancelled: "Ends \(plan.periodEnd.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "soon")"
        case .gracePeriod: "Payment problem"
        default: plan.isTrial ? "Trial" : "Active"
        }
    }

    /// In minutes. Nil without a plan.
    var minutesUsed: (used: Double, limit: Double)? {
        guard checksPlan, let allowance else { return nil }
        return (ledger.used(in: allowance).seconds / 60, allowance.limit.seconds / 60)
    }

    var minutesText: String {
        guard checksPlan else { return "Plan checks are off, because this build has nothing to sell." }
        guard let use = minutesUsed else { return "Finished projects and saved videos stay yours." }
        let used = use.used > 0 && use.used < 1 ? "Less than 1" : "\(Int(use.used.rounded()))"
        return "\(used) of \(Int(use.limit)) minutes used"
    }
}

private struct PersonSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var preferences = app.preferences
        SheetPage(title: "Your profile", closeLabel: "Done") {
            ListBox {
                field("Name") { TextField("Your name", text: $preferences.name).textContentType(.name) }
                field("Handle") {
                    HStack(spacing: 1) {
                        Text("@").foregroundStyle(Palette.dim)
                        TextField("yourhandle", text: Binding { preferences.handle } set: { preferences.handle = Self.clean($0) })
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                    }
                }
                field("Where") {
                    Picker("Where", selection: $preferences.platform) { ForEach(Preferences.Platform.allCases, id: \.self) { Text($0.rawValue) } }
                        .tint(Palette.action).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -12)
                }
                ToggleRow("Put my handle in file names", isOn: $preferences.namesFilesWithHandle)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("A saved video would be called").trimType(.small).foregroundStyle(Palette.dim)
                Text(fileName).trimType(.smallBold).foregroundStyle(Palette.text)
            }
            .padding(.vertical, 14)
            Text("This stays on your iPhone. TrimAI never looks up or connects to your accounts.").trimType(.small).foregroundStyle(Palette.dim)
            Button("Done") { dismiss() }.buttonStyle(.primary).padding(.top, 14)
        }
    }

    private var fileName: String {
        let handle = app.preferences.fileHandle
        return app.projects.first?.exportFileName(handle: handle) ?? [handle, "My-Video-V1-Clean.mp4"].compactMap { $0 }.joined(separator: "-")
    }

    private static func clean(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber || "._-".contains($0) }.prefix(30))
    }

    private func field<Field: View>(_ title: String, @ViewBuilder _ field: () -> Field) -> some View {
        HStack(spacing: 12) {
            Text(title).trimType(.bodyBold).foregroundStyle(Palette.text).frame(width: 74, alignment: .leading)
            field().trimType(.body).foregroundStyle(Palette.text)
        }
        .frame(minHeight: 57).rowLine()
    }
}
