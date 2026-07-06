import Foundation

/// 会議準備の結果と質疑練習のログの永続化。HistoryStore と同じ
/// Application Support/spinach/ 配下の JSON 保存パターン。
@MainActor
final class MeetingStore: ObservableObject {
    @Published private(set) var preps: [MeetingPrepResult] = []
    @Published private(set) var logs: [PracticeLog] = []

    static let maxEntries = 20

    private static func fileURL(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spinach", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private let prepsURL = fileURL("meeting_preps.json")
    private let logsURL = fileURL("practice_logs.json")

    init() {
        preps = Self.load(prepsURL)
        logs = Self.load(logsURL)
    }

    func addPrep(_ prep: MeetingPrepResult) {
        preps.insert(prep, at: 0)
        preps = Array(preps.prefix(Self.maxEntries))
        Self.save(preps, to: prepsURL)
    }

    func addLog(_ log: PracticeLog) {
        logs.insert(log, at: 0)
        logs = Array(logs.prefix(Self.maxEntries))
        Self.save(logs, to: logsURL)
    }

    private static func load<T: Decodable>(_ url: URL) -> [T] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([T].self, from: data) else { return [] }
        return Array(decoded.prefix(maxEntries))
    }

    private static func save<T: Encodable>(_ entries: [T], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// 逃げ道フレーズの編集・永続化。PromptStore と同じ「カスタマイズ時のみファイル保存」パターン
@MainActor
final class PhraseStore: ObservableObject {
    @Published var phrases: [String]

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spinach", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("escape_phrases.json")
    }()

    var isCustomized: Bool { phrases != EscapePhrases.all }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String].self, from: data),
           !saved.isEmpty {
            phrases = saved
        } else {
            phrases = EscapePhrases.all
        }
    }

    /// 空行と重複を除いて保存する（ForEach(id: \.self) の重複対策）
    func save(_ newPhrases: [String]) {
        var seen = Set<String>()
        phrases = newPhrases
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        if phrases.isEmpty { phrases = EscapePhrases.all }
        if isCustomized {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            if let data = try? encoder.encode(phrases) {
                try? data.write(to: fileURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    func resetToDefault() {
        phrases = EscapePhrases.all
        try? FileManager.default.removeItem(at: fileURL)
    }
}
