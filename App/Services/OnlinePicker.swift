import Foundation
import TrimCore
import TrimMedia

/// Asks an AI model which lines to leave out, and what a request to Pip means. The question goes through our own server, which holds the key and
/// only answers people with a plan. Only words are sent, and only once the creator said yes. Nil answers leave the work to the phone's own rules.
struct OnlinePicker: LinePicking {
    private enum Route {
        /// Our server, with the App Store's signed word that there's a plan.
        case server(URL, proof: String)
        #if DEBUG
        /// Straight to the AI service, with the key that scripts/install-newer.sh adds on the owner's Mac until the server has its own.
        case direct(key: String)
        #endif
    }

    private static let server: URL? = (Bundle.main.object(forInfoDictionaryKey: "TrimAccountURL") as? String)
        .flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.scheme == "https" ? $0.appending(path: "functions/v1/pip") : nil }

    #if DEBUG
    private static let key: String? = Bundle.main.url(forResource: "OnlinePicker", withExtension: "key")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    #endif

    /// Whether this copy of the app has anyone to ask.
    static var isAvailable: Bool { server != nil }

    /// Nil when there's nobody to ask, or no plan to show for it.
    static func ready(proof: String?) -> OnlinePicker? {
        #if DEBUG
        if let key { return OnlinePicker(route: .direct(key: key)) }
        #endif
        guard let server, let proof else { return nil }
        return OnlinePicker(route: .server(server, proof: proof))
    }

    private let route: Route
    /// Our own rules take over after this, so a slow connection never holds up a video for long.
    private let patience: TimeInterval = 12

    private struct Answer: Decodable { var answer: String?; var problem: String? }

    private struct Reply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { var content: String? }
            var finish_reason: String?
            var message: Message
        }
        struct Problem: Decodable { var message: String? }
        var choices: [Choice]?
        var error: Problem?
    }

    func choice(for lines: [SpokenLine]) async -> LineChoice? {
        let numbers: [String: Any] = ["type": "array", "items": ["type": "integer"]]
        let shape: [String: Any] = ["type": "object", "properties": ["cut": numbers, "check": numbers], "required": ["cut", "check"], "additionalProperties": false]
        let began = Date()
        func note(_ text: String) {
            #if DEBUG
            TestNotes.add("  Picking \(lines.count) lines online: \(text), \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
            #endif
        }
        guard let answer = await ask("lines", LineQuestion.rules, LineQuestion.prompt(for: lines), name: "cut", shape: shape, longest: 8000, note) else { return nil }
        guard let choice = LineQuestion.choice(from: answer, lineCount: lines.count) else {
            note("an answer it couldn't use, so our own rules did it")
            return nil
        }
        let names = { (numbers: Set<Int>) in numbers.sorted().map { String($0 + 1) }.joined(separator: " ") }
        note("left out [\(names(choice.leftOut))], to check [\(names(choice.toCheck))]")
        return choice
    }

    /// The answer as it came back, or nil when there was none in time.
    private func ask(_ kind: String, _ rules: String, _ question: String, name: String, shape: [String: Any], longest: Int, _ note: (String) -> Void) async -> String? {
        do {
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = patience
            settings.timeoutIntervalForResource = patience
            let session = URLSession(configuration: settings)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request(kind, rules, question, name: name, shape: shape, longest: longest))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if case .server = route {
                let found = try? JSONDecoder().decode(Answer.self, from: data)
                guard status == 200, let answer = found?.answer else {
                    note("no answer (\(status) \(found?.problem ?? "")), so our own rules did it")
                    return nil
                }
                return answer
            }
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            guard status == 200, let answer = reply?.choices?.first, answer.finish_reason == "stop" else {
                note("no answer (\(status) \(reply?.error?.message?.prefix(120) ?? "")), so our own rules did it")
                return nil
            }
            return answer.message.content
        } catch {
            note("\(error.localizedDescription) So our own rules did it")
            return nil
        }
    }

    /// The server has its own copy of the rules, so it can't be used to ask anything else. A test keeps the two the same.
    private func request(_ kind: String, _ rules: String, _ question: String, name: String, shape: [String: Any], longest: Int) throws -> URLRequest {
        switch route {
        case .server(let address, let proof):
            var request = URLRequest(url: address)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["kind": kind, "question": question, "proof": proof])
            return request
        #if DEBUG
        case .direct(let key): return try direct(key, rules, question, name: name, shape: shape, longest: longest)
        #endif
        }
    }

    #if DEBUG
    static let model = "openai/gpt-6.2-sol"

    /// The same question, with the same settings, as the server, scripts/line-test/run.py and scripts/pip-test/run.py.
    private func direct(_ key: String, _ rules: String, _ question: String, name: String, shape: [String: Any], longest: Int) throws -> URLRequest {
        let body: [String: Any] = [
            "model": Self.model, "max_tokens": longest,
            "messages": [["role": "system", "content": rules], ["role": "user", "content": question]],
            "response_format": ["type": "json_schema", "json_schema": ["name": name, "strict": true, "schema": shape]],
            "reasoning": ["effort": "medium"], "provider": ["require_parameters": true, "data_collection": "deny", "max_price": ["prompt": 2, "completion": 10]] as [String: Any],
        ]
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
    #endif
}

extension OnlinePicker: PipThinking {
    func answer(to request: String, about lines: [PipLine]) async -> String? {
        let numbers: [String: Any] = ["type": "array", "items": ["type": "integer"]]
        func one(of words: [String]) -> [String: Any] { ["type": "string", "enum": words] }
        let parts: [String: Any] = ["kind": one(of: ["edit", "ask", "none"]), "cut": numbers, "pace": one(of: ["same", "relaxed", "natural", "tight"]),
                                    "start": ["type": "integer"], "zoom": numbers, "captions": one(of: ["same", "on", "off"]), "say": ["type": "string"]]
        let shape: [String: Any] = ["type": "object", "properties": parts, "required": parts.keys.sorted(), "additionalProperties": false]
        return await ask("request", PipQuestion.rules, PipQuestion.prompt(for: request, about: lines), name: "edits", shape: shape, longest: 3000) {
            #if DEBUG
            TestNotes.add("  Asking Pip online: \($0)")
            #else
            _ = $0
            #endif
        }
    }
}

#if DEBUG
/// Gives the screen tests a fixed answer, so they need no key and no internet.
struct PretendPip: PipThinking {
    func answer(to request: String, about lines: [PipLine]) async -> String? {
        try? await Task.sleep(for: .seconds(1))
        return #"{"kind":"edit","cut":[2,4],"pace":"same","start":0,"zoom":[1],"captions":"same","say":"I’d lose the two lines that slow it down and zoom in on your hook."}"#
    }
}
#endif
