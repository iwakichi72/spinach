import Foundation

struct GenerationResult {
    var report: String
    var questions: [String]
    var suggestions: [String]
}

struct OllamaClient {
    static let baseURL = URL(string: "http://localhost:11434")!

    enum OllamaError: LocalizedError {
        case notRunning
        case noModels
        case badResponse(String)

        var errorDescription: String? {
            switch self {
            case .notRunning:
                return "Ollama に接続できません。`ollama serve` が起動しているか確認してください。"
            case .noModels:
                return "Ollama にモデルがありません。`ollama pull <model>` でモデルを取得してください。"
            case .badResponse(let detail):
                return "Ollama からの応答を解釈できませんでした: \(detail)"
            }
        }
    }

    static func listModels() async throws -> [String] {
        let url = baseURL.appendingPathComponent("api/tags")
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(from: url)
        } catch {
            throw OllamaError.notRunning
        }
        struct Tags: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        let tags = try JSONDecoder().decode(Tags.self, from: data)
        let names = tags.models.map(\.name)
        guard !names.isEmpty else { throw OllamaError.noModels }
        return names
    }

    static func generate(model: String, mode: ReportMode, input: String, promptTemplate: String, shorten: Bool) async throws -> GenerationResult {
        var messages: [[String: String]] = [
            ["role": "system", "content": Prompt.systemPrompt(for: mode, template: promptTemplate)],
            ["role": "user", "content": input],
        ]
        if shorten {
            messages.append(["role": "user", "content": Prompt.shortenInstruction])
        }
        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": false,
            "think": false,
            "options": ["temperature": 0.2],
        ]

        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 300

        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(for: request)
        } catch {
            throw OllamaError.notRunning
        }

        struct ChatResponse: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message?
            let error: String?
        }
        let response = try JSONDecoder().decode(ChatResponse.self, from: data)
        if let error = response.error {
            throw OllamaError.badResponse(error)
        }
        guard let content = response.message?.content else {
            throw OllamaError.badResponse(String(data: data, encoding: .utf8) ?? "")
        }
        return parse(content)
    }

    static func parse(_ content: String) -> GenerationResult {
        let qParts = content.components(separatedBy: Prompt.questionSeparator)
        let report = qParts[0].trimmingCharacters(in: .whitespacesAndNewlines)

        var questions: [String] = []
        var suggestions: [String] = []
        if qParts.count > 1 {
            let sParts = qParts[1].components(separatedBy: Prompt.suggestionSeparator)
            questions = itemLines(sParts[0])
            if sParts.count > 1 {
                suggestions = itemLines(sParts[1])
                    .map { $0.replacingOccurrences(of: "（←要記入）", with: "").trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != "なし" }
            }
        }
        return GenerationResult(report: report, questions: questions, suggestions: suggestions)
    }

    private static func itemLines(_ block: String) -> [String] {
        let lines: [String] = block
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                // 「1. 」「- 」などの行頭記号を除去
                line.replacingOccurrences(of: #"^([0-9]+[.)、]|[-・*])\s*"#, with: "", options: .regularExpression)
            }
        return Array(lines.prefix(3))
    }
}
