import SwiftUI
import TrimCore

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.scenePhase) private var phase

    private var allowsMotion: Bool { app.preferences.hasMotion && !reducesMotion }

    var body: some View {
        @Bindable var app = app
        ZStack {
            Palette.canvas.ignoresSafeArea()
            if app.intro.isFinished, asksToSignIn {
                SignInScreen().transition(.opacity)
            } else if app.intro.isFinished {
                home.transition(.opacity)
            } else {
                OnboardingFlow().transition(.opacity)
            }
        }
        .animation(allowsMotion ? .trimQuick : nil, value: app.intro.isFinished)
        .animation(allowsMotion ? .trimQuick : nil, value: asksToSignIn)
        .toasts()
        .environment(\.allowsMotion, allowsMotion)
        .preferredColorScheme(app.preferences.colorScheme)
        .sheet(item: $app.sheet, onDismiss: app.sheetDidClose) { sheet in
            Group {
                switch sheet {
                case .create: CreateSheet()
                case .activity: ActivitySheet()
                case .processing(let jobs): ProcessingSheet(jobs: jobs)
                case .offer: OfferScreen(place: .sheet)
                case .versions(let id): VersionsSheet(id: id)
                }
            }
            .environment(\.allowsMotion, allowsMotion)
        }
        .fullScreenCover(item: $app.camera, onDismiss: app.cameraDidClose) { CameraScreen(purpose: $0).environment(\.allowsMotion, allowsMotion) }
        .task { await app.start() }
        .onChange(of: phase) { if phase == .active { app.becameActive() } }
    }

    private var asksToSignIn: Bool { app.account.isAvailable && app.account.person == nil && !app.preferences.hasSeenSignIn }

    private var home: some View {
        @Bindable var app = app
        return NavigationStack(path: $app.path) {
            ZStack(alignment: .bottom) {
                switch app.tab {
                case .studio: StudioScreen()
                case .profile: ProfileScreen()
                }
                Dock()
            }
            .background(Palette.canvas)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppModel.Route.self) { route in
                screen(route).toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    @ViewBuilder private func screen(_ route: AppModel.Route) -> some View {
        switch route {
        case .projects: ProjectsScreen()
        case .saves: ProjectsScreen(filter: .saved)
        case .review: ReviewScreen()
        case .script: ScriptScreen()
        case .brief: DraftBriefScreen()
        case .editor(let id): EditorScreen(id: id).id(id)
        case .export(let id): ExportScreen(id: id)
        case .saved(let id, let export): SavedScreen(id: id, export: export)
        case .preferences: PreferencesScreen()
        case .plan: PlanScreen()
        case .storage: StorageScreen()
        case .deleted: DeletedScreen()
        case .help: HelpScreen()
        }
    }
}

// MARK: Dock

private struct Dock: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    var body: some View {
        HStack(spacing: 0) {
            tab(.studio, "Studio", "house")
            Spacer(minLength: 6)
            Button { app.sheet = .create } label: {
                Image(systemName: "plus").font(.system(size: 25, weight: .semibold)).foregroundStyle(Palette.onApricot)
                    .frame(width: 58, height: 58).background(Palette.apricot, in: .circle)
                    .shadow(color: Color(hex: 0xE46928).opacity(0.18), radius: 5, y: 4)
            }
            .buttonStyle(.press).accessibilityLabel("Create").accessibilityIdentifier("create")
            Spacer(minLength: 6)
            tab(.profile, "Profile", "person")
        }
        .padding(.horizontal, 11)
        .frame(height: 72)
        .background {
            Capsule().fill(Palette.card.opacity(isOpaque ? 1 : 0.9))
                .background(.ultraThinMaterial, in: .capsule)
                .shadow(color: Color(hex: 0x2E231C).opacity(0.13), radius: 15, y: 7)
        }
        .padding(.horizontal, 23).padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tab(_ tab: AppModel.Tab, _ title: String, _ symbol: String) -> some View {
        Button {
            if app.tab != tab { Feedback.send(.choice) }
            app.tab = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: app.tab == tab ? symbol + ".fill" : symbol).font(.system(size: 20, weight: .medium)).frame(height: 24)
                Text(title).trimType(.captionBold)
            }
            .foregroundStyle(app.tab == tab ? Palette.text : Palette.dim)
            .frame(maxWidth: 107, minHeight: 58)
            .background(app.tab == tab ? Palette.well : .clear, in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(app.tab == tab ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: Pieces shared by every screen

/// Back, a title in the middle, and up to one action.
struct ScreenHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Text(title).trimType(.action).foregroundStyle(Palette.text).lineLimit(1).titleSizeLimit()
                .padding(.horizontal, 56).accessibilityAddTraits(.isHeader)
            HStack {
                CircleButton(symbol: "chevron.left", label: "Back") { dismiss() }
                Spacer()
                trailing
            }
        }
        .frame(minHeight: 56).padding(.horizontal, 16)
        .background(EdgeSwipeBack())
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// A pushed screen with a header, scrolling content and an optional button that stays in reach.
struct Page<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            footer.padding(.horizontal, 20).padding(.bottom, 8)
        }
        .background(Palette.canvas.ignoresSafeArea())
    }
}

extension Page where Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title: title, content: content) { EmptyView() } }
}

extension View {
    /// Sheets cover the root view, so each one shows the same message itself.
    func toasts() -> some View { overlay(alignment: .top) { ToastView() } }
}

private struct ToastView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion

    var body: some View {
        Group {
            if let toast = app.toast {
                Text(toast.text).trimType(.smallBold).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    .background(Color(hex: 0x19191F), in: .rect(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                    .padding(.horizontal, 24).padding(.top, 6)
                    .transition(allowsMotion ? .move(edge: .top).combined(with: .opacity) : .opacity)
                    .onTapGesture { app.toast = nil }
                    .task(id: toast) {
                        try? await Task.sleep(for: .seconds(2.6))
                        if !Task.isCancelled { app.toast = nil }
                    }
                    .accessibilityHidden(true)
            }
        }
        .animation(.trimQuick, value: app.toast)
    }
}

/// Hiding the system bar also turns off the swipe back from the edge. This turns it on again for screens that want it.
private struct EdgeSwipeBack: UIViewControllerRepresentable {
    final class Holder: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer, gesture.delegate === self else { return }
            gesture.delegate = nil
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }

    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ holder: Holder, context: Context) {}
}
