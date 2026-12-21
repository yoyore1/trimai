import AuthenticationServices
import SwiftUI

/// Asked once, after the introduction. Editing works without it, so there's always a way past.
struct SignInScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            Image("TrimPip").resizable().scaledToFit().frame(maxHeight: 230).accessibilityHidden(true)
            Text("Log in to TrimAI").trimType(.screen).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                .minimumScaleFactor(0.7).titleSizeLimit().accessibilityAddTraits(.isHeader).padding(.top, 22)
            Text("Your videos stay on this iPhone. We only get your name, email and picture.").trimType(.body).foregroundStyle(Palette.dim)
                .multilineTextAlignment(.center).lineSpacing(2).padding(.top, 10)
            Spacer(minLength: 24)
            LoginButtons()
            Button("Not now") { app.preferences.hasSeenSignIn = true }.buttonStyle(LinkStyle(colour: Palette.dim)).padding(.top, 6)
                .disabled(app.account.isWorking).accessibilityIdentifier("skip-sign-in")
        }
        .padding(.horizontal, 23).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas.ignoresSafeArea())
    }
}

/// Every way to log in, the same size.
struct LoginButtons: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 10) {
            if app.account.hasApple {
                SignInWithAppleButton(.continue, onRequest: app.account.prepare) { answer in Task { _ = await app.signIn(with: answer) } }
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black).id(scheme)
                    .frame(height: 55).clipShape(.rect(cornerRadius: 19, style: .continuous))
                    .disabled(app.account.isWorking).accessibilityIdentifier("apple-sign-in")
            }
            GoogleButton()
        }
    }
}

struct GoogleButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Button { Task { _ = await app.signIn(with: browser) } } label: {
            HStack(spacing: 11) {
                if app.account.isWorking { ProgressView().tint(Color(hex: 0x1F1F1F)) } else { Image("GoogleMark").resizable().frame(width: 20, height: 20) }
                Text("Continue with Google").trimType(.action)
            }
            .foregroundStyle(Color(hex: 0x1F1F1F)).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 55)
            .background(.white, in: .rect(cornerRadius: 19, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(Color(hex: 0x747775).opacity(0.5)) }
        }
        .buttonStyle(.press).disabled(app.account.isWorking).accessibilityIdentifier("google-sign-in")
    }
}
