import Foundation

/// 最上位のタブ。既存4つは ReportMode にマップし、会議系2つは専用画面を持つ
enum AppTab: String, CaseIterable, Identifiable {
    case progress = "進捗報告"
    case consult = "相談・質問"
    case specCheck = "仕様確認"
    case incident = "障害一報"
    case meetingPrep = "会議準備"
    case practice = "質疑練習"

    var id: String { rawValue }

    var reportMode: ReportMode? {
        switch self {
        case .progress: return .progress
        case .consult: return .consult
        case .specCheck: return .specCheck
        case .incident: return .incident
        case .meetingPrep, .practice: return nil
        }
    }

    /// 履歴クリック時などにレポートモードから対応タブへ切り替えるための逆引き
    init(reportMode: ReportMode) {
        switch reportMode {
        case .progress: self = .progress
        case .consult: self = .consult
        case .specCheck: self = .specCheck
        case .incident: self = .incident
        }
    }
}

// MARK: - 会議準備（F-6）

enum QAQuadrant: String, Codable, CaseIterable, Identifiable {
    case tech = "技術"
    case schedule = "スケジュール"
    case cost = "コスト"
    case risk = "リスク"

    var id: String { rawValue }
}

enum AnswerReadiness: String, Codable {
    case immediate = "即答可"
    case takeBack = "持ち帰り推奨"
}

struct QAItem: Codable, Identifiable {
    let id: UUID
    let quadrant: QAQuadrant
    let question: String
    let answerDraft: String
    let readiness: AnswerReadiness

    /// 資料から答えが作れず「（←要記入）」が残っている＝会議前に埋めるべき危険箇所
    var needsFill: Bool { answerDraft.contains("（←要記入）") }
}

struct MeetingPrepInput: Codable {
    var purpose: String = ""
    var participants: String = ""
    var materials: String = ""
}

struct MeetingPrepResult: Codable, Identifiable {
    let id: UUID
    let date: Date
    let input: MeetingPrepInput
    var agenda: String
    var script: String
    var qaItems: [QAItem]

    /// 想定問答集のコピー・練習コンテキスト用プレーンテキスト
    var qaText: String {
        QAQuadrant.allCases.compactMap { quadrant -> String? in
            let items = qaItems.filter { $0.quadrant == quadrant }
            guard !items.isEmpty else { return nil }
            let body = items.map { item in
                "Q: \(item.question)\nA: \(item.answerDraft)\n対応: \(item.readiness.rawValue)"
            }.joined(separator: "\n\n")
            return "◆ \(quadrant.rawValue)\n\(body)"
        }.joined(separator: "\n\n")
    }

    /// アジェンダ・台本・想定問答をまとめた「すべてコピー」用テキスト
    var fullText: String {
        [
            unresolvedChecklistText.isEmpty ? nil : "■ \(unresolvedChecklistText)",
            agenda.isEmpty ? nil : "■ アジェンダ\n\(agenda)",
            script.isEmpty ? nil : "■ 説明台本\n\(script)",
            qaItems.isEmpty ? nil : "■ 想定問答集\n\(qaText)",
        ].compactMap { $0 }.joined(separator: "\n\n")
    }

    var unresolvedQAItems: [QAItem] {
        qaItems.filter(\.needsFill)
    }

    var unresolvedChecklistText: String {
        guard !unresolvedQAItems.isEmpty else { return "" }
        let lines = unresolvedQAItems.enumerated().map { index, item in
            "\(index + 1). [\(item.quadrant.rawValue)] \(item.question)\n   \(item.answerDraft)"
        }
        return "会議前に埋めること（\(unresolvedQAItems.count)件）\n" + lines.joined(separator: "\n")
    }
}

// MARK: - 質疑練習（F-7）

enum Strictness: String, Codable, CaseIterable, Identifiable {
    case normal = "普通"
    case mean = "意地悪"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .normal: return "普通"
        case .mean: return "厳しめ"
        }
    }

    var helpText: String {
        switch self {
        case .normal:
            return "回答を素直に受け取り、次の質問へ進みます"
        case .mean:
            return "数字の根拠や曖昧な箇所を1回だけ深掘りします"
        }
    }
}

struct PracticeTurn: Codable, Identifiable {
    let id: UUID
    let question: String
    var userAnswer: String?
    var feedback: String?
}

struct PracticeLog: Codable, Identifiable {
    let id: UUID
    let date: Date
    let prepId: UUID?
    let prepPurpose: String
    let strictness: Strictness
    var turns: [PracticeTurn]
    var summary: String?
}

// MARK: - 逃げ道フレーズ（F-8）

enum EscapePhrases {
    static let all = [
        "正確にお答えしたいので、持ち帰って本日中に回答します",
        "ご質問の意図は〜という理解で合っていますか？",
        "その点は〇〇さんの領域なので、補足いただけますか",
    ]
}

struct GenerationActionStatus {
    let input: String
    let selectedModel: String
    let isLoading: Bool

    var canGenerate: Bool {
        message == nil
    }

    var message: String? {
        if isLoading {
            return "整形中です"
        }
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "メモを入力すると整形できます"
        }
        if selectedModel.isEmpty {
            return "Ollamaモデルを選択してください"
        }
        return nil
    }
}
