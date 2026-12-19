#if DEBUG
import Foundation
import SwiftUI
import TrimCore
import TrimMedia

/// Asks an AI model which lines to leave out. Only for trying it on the owner's own iPhone: the key is added by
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
        let began = Date()
        func note(_ text: String) { TestNotes.add("  Picking \(lines.count) lines online: \(text), \(String(format: "%.1f", Date().timeIntervalSince(began))) s") }
        do {
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = patience
            settings.timeoutIntervalForResource = patience
            let session = URLSession(configuration: settings)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request(for: lines))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let reply = try? JSONDecoder().decode(Reply.self, from: data)
            guard status == 200, let answer = reply?.choices?.first, answer.finish_reason == "stop" else {
                note("no answer (\(status) \(reply?.error?.message?.prefix(120) ?? "")), so our own rules did it")
                return nil
            }
            guard let choice = LineQuestion.choice(from: answer.message.content ?? "", lineCount: lines.count) else {
                note("an answer it couldn't use, so our own rules did it")
                return nil
            }
            let names = { (numbers: Set<Int>) in numbers.sorted().map { String($0 + 1) }.joined(separator: " ") }
            note("left out [\(names(choice.leftOut))], to check [\(names(choice.toCheck))]")
            return choice
        } catch {
            note("\(error.localizedDescription) So our own rules did it")
            return nil
        }
    }

    /// The same question, with the same settings, as scripts/line-test/run.py.
    private func request(for lines: [SpokenLine]) throws -> URLRequest {
        let numbers: [String: Any] = ["type": "array", "items": ["type": "integer"]]
        let shape: [String: Any] = ["type": "object", "properties": ["cut": numbers, "check": numbers], "required": ["cut", "check"], "additionalProperties": false]
        let body: [String: Any] = [
            "model": Self.model, "max_tokens": 8000,
            "messages": [["role": "system", "content": LineQuestion.rules], ["role": "user", "content": LineQuestion.prompt(for: lines)]],
            "response_format": ["type": "json_schema", "json_schema": ["name": "cut", "strict": true, "schema": shape]],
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

struct OnlinePickerRow: View {
    @AppStorage(OnlinePicker.setting) private var isOn = true

    var body: some View {
        ListBox {
            ToggleRow("Pick lines online", detail: "Sends the words, never the video. Off uses the rules on this iPhone", token: Token("sparkles"), isOn: $isOn)
        }
    }
}
#endif
