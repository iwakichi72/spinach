import Foundation

/// Ollama 接続先の設定。UserDefaults に永続化する。
/// OllamaClient は nonisolated な `currentBaseURL` から都度読むため、
/// バックグラウンドの TaskGroup からも安全に参照できる。
@MainActor
final class AppSettings: ObservableObject {
    nonisolated static let defaultHost = "localhost"
    nonisolated static let defaultPort = 11434

    private nonisolated static let hostKey = "ollamaHost"
    private nonisolated static let portKey = "ollamaPort"

    @Published var host: String
    @Published var port: Int

    init() {
        let defaults = UserDefaults.standard
        host = defaults.string(forKey: Self.hostKey) ?? Self.defaultHost
        let savedPort = defaults.integer(forKey: Self.portKey)
        port = savedPort > 0 ? savedPort : Self.defaultPort
    }

    var isCustomized: Bool {
        host != Self.defaultHost || port != Self.defaultPort
    }

    func save() {
        let defaults = UserDefaults.standard
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        host = trimmed.isEmpty ? Self.defaultHost : trimmed
        if port <= 0 || port > 65535 { port = Self.defaultPort }
        defaults.set(host, forKey: Self.hostKey)
        defaults.set(port, forKey: Self.portKey)
    }

    func resetToDefault() {
        host = Self.defaultHost
        port = Self.defaultPort
        UserDefaults.standard.removeObject(forKey: Self.hostKey)
        UserDefaults.standard.removeObject(forKey: Self.portKey)
    }

    /// OllamaClient が都度読む接続先 URL（UserDefaults はスレッド安全）
    nonisolated static var currentBaseURL: URL {
        let defaults = UserDefaults.standard
        let host = defaults.string(forKey: hostKey) ?? defaultHost
        let savedPort = defaults.integer(forKey: portKey)
        let port = savedPort > 0 ? savedPort : defaultPort
        return URL(string: "http://\(host):\(port)") ?? URL(string: "http://localhost:11434")!
    }
}
