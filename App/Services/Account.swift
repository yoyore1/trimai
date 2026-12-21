import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI
import TrimCore

/// Who is signed in. Only what Apple or Google shares, which is a name, an email address and maybe a picture: no video, words or script ever goes with it.
/// The server's address and the two public IDs come from the build settings, so a copy without them has no sign-in.
@MainActor @Observable
final class Account {
    struct Person: Codable, Equatable {
        let id: String
        var email: String?
        var name: String?
    }

    enum Problem: Error { case offline, refused }

    private struct Session: Codable {
        var access: String
        var refresh: String
        var ends: Date
        var person: Person
    }

    private struct Setup {
        let server: URL
        let key: String
        let google: String
        /// Google sends the answer back to this, which only this app can read.
        var scheme: String { google.split(separator: ".").reversed().joined(separator: ".") }
        var answer: String { "\(scheme):/oauth2redirect" }
    }

    private(set) var person: Person?
    private(set) var isWorking = false
    @ObservationIgnored private var session: Session? { didSet { person = session?.person } }
    @ObservationIgnored private let setup: Setup?

    init() {
        func setting(_ key: String) -> String { (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces) }
        let (key, google) = (setting("TrimAccountKey"), setting("TrimGoogleClientID"))
        if let server = URL(string: setting("TrimAccountURL")), server.scheme == "https", !key.isEmpty, !google.isEmpty {
            setup = Setup(server: server, key: key, google: google)
            session = Vault.load().flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
            person = session?.person
        } else {
            setup = nil
        }
    }

    var isAvailable: Bool { setup != nil }
    /// Apple's button only works in a copy that was signed for it.
    var hasApple: Bool { isAvailable && Bundle.main.object(forInfoDictionaryKey: "TrimAppleSignIn") as? String == "YES" }
    @ObservationIgnored private var appleNonce = ""

    // MARK: Signing in

    /// Opens Google's own page. True once the server knows who it is, false when the creator closed the page.
    func signIn(with browser: WebAuthenticationSession) async throws -> Bool {
        guard let setup, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        // Each is used once. They tie Google's answer to this very request, so nobody can slip in another one.
        let (state, verifier, nonce) = (Self.random(), Self.random(), Self.random())
        var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        page.queryItems = [
            .init(name: "client_id", value: setup.google), .init(name: "redirect_uri", value: setup.answer),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: "openid email profile"),
            .init(name: "state", value: state), .init(name: "code_challenge", value: Self.hash(verifier).base64URL),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "nonce", value: Self.hash(nonce).hex),
            .init(name: "prompt", value: "select_account"),
        ]
        let answer: URL
        do {
            answer = try await browser.authenticate(using: page.url!, callbackURLScheme: setup.scheme)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return false
        }
        let values = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { values.first { $0.name == name }?.value }
        if value("error") == "access_denied" { return false }
        guard value("state") == state, let code = value("code") else { throw Problem.refused }

        struct Tokens: Decodable { var id_token: String; var access_token: String }
        var form = URLComponents()
        form.queryItems = [
            .init(name: "client_id", value: setup.google), .init(name: "code", value: code), .init(name: "code_verifier", value: verifier),
            .init(name: "grant_type", value: "authorization_code"), .init(name: "redirect_uri", value: setup.answer),
        ]
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // A plus sign would be read as a space.
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let tokens = try JSONDecoder().decode(Tokens.self, from: try await Self.send(request))
        try await open(["provider": "google", "id_token": tokens.id_token, "access_token": tokens.access_token, "nonce": nonce], kind: "id_token")
        return true
    }

    /// What Apple's own sheet asks for. The one-time secret ties its answer to this request.
    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        appleNonce = Self.random()
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.hash(appleNonce).hex
    }

    /// True once the server knows who it is, false when the creator closed Apple's sheet.
    func signIn(with answer: Result<ASAuthorization, Error>) async throws -> Bool {
        guard setup != nil, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        let authorization: ASAuthorization
        do { authorization = try answer.get() } catch let error as ASAuthorizationError where error.code == .canceled { return false }
        guard let person = authorization.credential as? ASAuthorizationAppleIDCredential,
              let token = person.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { throw Problem.refused }
        // Apple tells the name to the app, only the very first time, and never to the server.
        let name = person.fullName.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) } ?? ""
        try await open(["provider": "apple", "id_token": token, "nonce": appleNonce], kind: "id_token", name: name.isEmpty ? nil : name)
        return true
    }

    // MARK: Leaving

    /// This iPhone forgets the sign-in even when the server can't be reached.
    func signOut() async {
        if let session, let request = request("auth/v1/logout?scope=local", token: session.access) { _ = try? await Self.send(request) }
        forget()
    }

    /// Removes the account itself. Nothing is forgotten here until the server says it's gone.
    func delete() async throws {
        guard session != nil else { return }
        isWorking = true
        defer { isWorking = false }
        if let session, session.ends < Date().addingTimeInterval(60) { try await open(["refresh_token": session.refresh], kind: "refresh_token") }
        guard let session, let request = request("rest/v1/rpc/delete_my_account", token: session.access) else { throw Problem.refused }
        _ = try await Self.send(request)
        forget()
    }

    private func forget() {
        session = nil
        Vault.save(nil)
    }

    // MARK: The server

    private func open(_ body: [String: String], kind: String, name: String? = nil) async throws {
        struct Reply: Decodable {
            struct User: Decodable {
                struct Details: Decodable { var full_name: String?; var name: String? }
                var id: String
                var email: String?
                var user_metadata: Details?
            }
            var access_token: String
            var refresh_token: String
            var expires_in: Double
            var user: User
        }
        guard let request = request("auth/v1/token?grant_type=\(kind)", body: body) else { throw Problem.refused }
        let reply = try JSONDecoder().decode(Reply.self, from: try await Self.send(request))
        let person = Person(id: reply.user.id, email: reply.user.email,
                            name: reply.user.user_metadata?.full_name ?? reply.user.user_metadata?.name ?? name ?? (person?.id == reply.user.id ? person?.name : nil))
        let new = Session(access: reply.access_token, refresh: reply.refresh_token, ends: Date().addingTimeInterval(reply.expires_in), person: person)
        session = new
        Vault.save(try? JSONEncoder().encode(new))
    }

    private func request(_ path: String, token: String? = nil, body: [String: String] = [:]) -> URLRequest? {
        guard let setup, let url = URL(string: path, relativeTo: setup.server) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(setup.key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONEncoder().encode(body)
        return request
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 20
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession(configuration: .ephemeral).data(for: request) } catch { throw Problem.offline }
        guard let status = (response as? HTTPURLResponse)?.statusCode, 200..<300 ~= status else {
            #if DEBUG
            // Which step said no, without anything private.
            TestNotes.add("  Sign-in: \(request.url?.host() ?? "") answered \((response as? HTTPURLResponse)?.statusCode ?? 0)")
            #endif
            throw Problem.refused
        }
        return data
    }

    // MARK: One-time secrets

    private static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }
    private static func hash(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// The iPhone's own safe for the sign-in. It isn't copied to other phones or into backups that can be read elsewhere.
private enum Vault {
    private static let place: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "TrimAI account", kSecAttrAccount as String: "session",
    ]

    static func load() -> Data? {
        var found: CFTypeRef?
        let question = place.merging([kSecReturnData as String: true]) { $1 }
        return SecItemCopyMatching(question as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    static func save(_ data: Data?) {
        SecItemDelete(place as CFDictionary)
        guard let data else { return }
        let item = place.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }
}
