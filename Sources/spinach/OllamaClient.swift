import Foundation

struct GenerationResult {
    var report: String
    var questions: [String]
    var suggestions: [String]
}

struct ChatMessage {
    let role: String   // "system" / "user" / "assistant"
    let content: String
}

struct OllamaClient {
    /// 接続先。設定（UserDefaults）から都度読む。可変 static を避けるため computed にする
    static var baseURL: URL {
        AppSettings.currentBaseURL
    }

    enum OllamaError: LocalizedError {
        case connectionRefused(host: String)
        case timeout
        case noModels
        case badResponse(String)
        case transport(String)

        var errorDescription: String? {
            switch self {
            case .connectionRefused(let host):
                return "Ollama に接続できません（\(host)）。"
            case .timeout:
                return "応答がタイムアウトしました。"
            case .noModels:
                return "Ollama にモデルがありません。"
            case .badResponse(let detail):
                return "Ollama からの応答を解釈できませんでした: \(detail)"
            case .transport(let detail):
                return "通信エラーが発生しました: \(detail)"
            }
        }

        /// UI のヒント行に表示する対処法
        var recoveryHint: String? {
            switch self {
            case .connectionRefused:
                return "ターミナルで ollama serve を実行してください。接続先を変えている場合は設定を確認してください。"
            case .timeout:
                return "モデルの初回ロード中の可能性があります。少し待ってから再試行してください。"
            case .noModels:
                return "ターミナルで ollama pull <model> を実行してモデルを取得してください。"
            case .badResponse:
                return "別のモデルに切り替えて再試行してください。"
            case .transport:
                return "ネットワーク環境と接続設定を確認してください。"
            }
        }
    }

    /// URLSession のエラーを OllamaError に分類する。キャンセルは必ず再 throw する
    private static func mapTransportError(_ error: Error, host: String) throws -> Never {
        if error is CancellationError { throw error }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                throw CancellationError()
            case .timedOut:
                throw OllamaError.timeout
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                throw OllamaError.connectionRefused(host: host)
            default:
                throw OllamaError.transport(urlError.localizedDescription)
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain {
            throw OllamaError.connectionRefused(host: host)
        }
        throw OllamaError.transport(error.localizedDescription)
    }

    /// baseURL を明示指定すると接続テスト（保存前のドラフト設定確認）に使える
    static func listModels(baseURL override: URL? = nil) async throws -> [String] {
        let base = override ?? baseURL
        let url = base.appendingPathComponent("api/tags")
        let data: Data
        do {
            (data, _) = try await URLSession.shared.data(from: url)
        } catch {
            try mapTransportError(error, host: base.absoluteString)
        }
        struct Tags: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        let tags: Tags
        do {
            tags = try JSONDecoder().decode(Tags.self, from: data)
        } catch {
            throw OllamaError.badResponse(String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        let names = tags.models.map(\.name)
        guard !names.isEmpty else { throw OllamaError.noModels }
        return names
    }

    static func generate(model: String, mode: ReportMode, input: String, promptTemplate: String, shorten: Bool) async throws -> GenerationResult {
        var messages: [ChatMessage] = [
            ChatMessage(role: "system", content: Prompt.systemPrompt(for: mode, template: promptTemplate)),
            ChatMessage(role: "user", content: input),
        ]
        if shorten {
            messages.append(ChatMessage(role: "user", content: Prompt.shortenInstruction))
        }
        return parse(try await chat(model: model, messages: messages))
    }

    /// 会話履歴を渡せる汎用チャット呼び出し。会議準備・質疑練習のマルチターンでも使う
    static func chat(model: String, messages: [ChatMessage], temperature: Double = 0.2) async throws -> String {
        let body: [String: Any] = [
            "model": model,
            "messages": messages.map { ["role": $0.role, "content": $0.content] },
            "stream": false,
            "think": false,
            "options": ["temperature": temperature],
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
            try mapTransportError(error, host: baseURL.absoluteString)
        }

        struct ChatResponse: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message?
            let error: String?
        }
        let response: ChatResponse
        do {
            response = try JSONDecoder().decode(ChatResponse.self, from: data)
        } catch {
            throw OllamaError.badResponse(String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        if let error = response.error {
            throw OllamaError.badResponse(error)
        }
        guard let content = response.message?.content else {
            throw OllamaError.badResponse(String(data: data, encoding: .utf8) ?? "")
        }
        return content
    }

    static func parse(_ content: String) -> GenerationResult {
        let (report, tail) = SeparatorSplitter.split(content, at: "QUESTIONS")
        var questions: [String] = []
        var suggestions: [String] = []
        if let tail {
            let (qBlock, sBlock) = SeparatorSplitter.split(tail, at: "SUGGESTIONS")
            questions = itemLines(qBlock)
            if let sBlock {
                suggestions = itemLines(sBlock)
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

/// 「===KEYWORD===」形式のセパレータ行を寛容に検出する共通スプリッタ。
/// モデルが「== questions ==」「=== QUESTIONS === :」のように崩しても行単位で検出する。
enum SeparatorSplitter {
    /// 行がセパレータかどうか判定し、キーワードを返す（例: "NEXT", "SUMMARY"）
    static func separatorKeyword(of line: String) -> String? {
        let pattern = #"^\s*[=＝]{2,}\s*([A-Za-z]+)\s*[=＝]{2,}[\s:：]*$"#
        guard let range = line.range(of: pattern, options: .regularExpression) else { return nil }
        let matched = String(line[range])
        let keyword = matched.replacingOccurrences(of: #"[=＝\s:：]"#, with: "", options: .regularExpression)
        return keyword.uppercased()
    }

    /// content を最初に現れた指定キーワードのセパレータ行で2分割する。
    /// 戻り値: (前半 trimmed, 後半 trimmed または nil = セパレータなし)
    static func split(_ content: String, at keyword: String) -> (String, String?) {
        let lines = content.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            if separatorKeyword(of: line) == keyword.uppercased() {
                let head = lines[..<index].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let tail = lines[(index + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                return (head, tail)
            }
        }
        return (content.trimmingCharacters(in: .whitespacesAndNewlines), nil)
    }
}
