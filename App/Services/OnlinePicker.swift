#if DEBUG
import Foundation
import SwiftUI
import TrimCore
import TrimMedia

/// Asks an AI model which lines to leave out, and what a request to Pip means. Only for trying it on the owner's own iPhone: the key is added by
/// scripts/install-newer.sh after the build, so it's never in Git or on GitHub, and Release builds have none of this.
/// Before anyone else gets it, the question has to go through a server that holds the key. See PLAN.md.
struct OnlinePicker: LinePicking {
    static let setting = "trim.onlinePicker"
    static let model = "openai/gpt-6.2-sol"

    static let key: String? = Bundle.main.url(forResource: "OnlinePicker", withExtension: "key")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }

    /// Nil when there's no key, or when the owner turned it off.
    static var ready: OnlinePicker? {
        guard UserDefaults.standard.object(forKey: setting) as? Bool ?? true else { return nil }
        return key.map { OnlinePicker(key: $0) }
    }

    let key: String
    var address = URL(string: "https://openrouter.ai/api/v1/chat/completions")!
    /// Our own rules take over after this, so a slow connection never holds up a video for long.
    var patience: TimeInterval = 10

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
        func note(_ text: String) { TestNotes.add("  Picking \(lines.count) lines online: \(text), \(String(format: "%.1f", Date().timeIntervalSince(began))) s") }
        guard let answer = await ask(LineQuestion.rules, LineQuestion.prompt(for: lines), name: "cut", shape: shape, longest: 8000, note) else { return nil }
        guard let choice = LineQuestion.choice(from: answer, lineCount: lines.count) else {
            note("an answer it couldn't use, so our own rules did it")
            return nil
        }
        let names = { (numbers: Set<Int>) in numbers.sorted().map { String($0 + 1) }.joined(separator: " ") }
        note("left out [\(names(choice.leftOut))], to check [\(names(choice.toCheck))]")
        return choice
    }

    /// The answer as it came back, or nil when there was none in time.
    private func ask(_ rules: String, _ question: String, name: String, shape: [String: Any], longest: Int, _ note: (String) -> Void) async -> String? {
        do {
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = patience
            settings.timeoutIntervalForResource = patience
            let session = URLSession(configuration: settings)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request(rules, question, name: name, shape: shape, longest: longest))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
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

    /// The same question, with the same settings, as scripts/line-test/run.py and scripts/pip-test/run.py.
    private func request(_ rules: String, _ question: String, name: String, shape: [String: Any], longest: Int) throws -> URLRequest {
        let body: [String: Any] = [
            "model": Self.model, "max_tokens": longest,
            "messages": [["role": "system", "content": rules], ["role": "user", "content": question]],
            "response_format": ["type": "json_schema", "json_schema": ["name": name, "strict": true, "schema": shape]],
            "reasoning": ["effort": "medium"], "provider": ["require_parameters": true, "max_price": ["prompt": 2, "completion": 10]] as [String: Any],
        ]
        var request = URLRequest(url: address)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

extension OnlinePicker: PipThinking {
    func answer(to request: String, about lines: [PipLine]) async -> String? {
        let numbers: [String: Any] = ["type": "array", "items": ["type": "integer"]]
        func one(of words: [String]) -> [String: Any] { ["type": "string", "enum": words] }
        let parts: [String: Any] = ["kind": one(of: ["edit", "ask", "none"]), "cut": numbers, "pace": one(of: ["same", "relaxed", "natural", "tight"]),
                                    "start": ["type": "integer"], "zoom": numbers, "captions": one(of: ["same", "on", "off"]), "say": ["type": "string"]]
        let shape: [String: Any] = ["type": "object", "properties": parts, "required": parts.keys.sorted(), "additionalProperties": false]
        return await ask(PipQuestion.rules, PipQuestion.prompt(for: request, about: lines), name: "edits", shape: shape, longest: 3000) {
            TestNotes.add("  Asking Pip online: \($0)")
        }
    }
}

/// Gives the screen tests a fixed answer, so they need no key and no internet.
struct PretendPip: PipThinking {
    func answer(to request: String, about lines: [PipLine]) async -> String? {
        try? await Task.sleep(for: .seconds(1))
        return #"{"kind":"edit","cut":[2,4],"pace":"same","start":0,"zoom":[1],"captions":"same","say":"I’d lose the two lines that slow it down and zoom in on your opening."}"#
    }
}

struct OnlinePickerRow: View {
    @AppStorage(OnlinePicker.setting) private var isOn = true

    var body: some View {
        ListBox {
            ToggleRow("Smarter Pip", detail: "Picks lines and understands requests online. Sends the words, never the video", token: Token("sparkles"), isOn: $isOn)
        }
    }
}
#endif
