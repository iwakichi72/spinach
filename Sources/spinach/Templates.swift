import Foundation

enum ReportMode: String, CaseIterable, Identifiable, Codable {
    case progress = "進捗報告"
    case consult = "相談・質問"
    case specCheck = "仕様確認"
    case incident = "障害一報"

    var id: String { rawValue }

    var template: String {
        switch self {
        case .progress:
            return """
            【進捗】タスク名
            状況: 順調 / 遅れあり / 停滞
            完了: （今日終わったこと）
            次: （次にやること）
            懸念: なし / あり→一文で
            """
        case .consult:
            return """
            【相談】〇〇について（所要: 〇分）
            やろうとしていること:
            詰まっている点:
            自分の考え: （仮説。入力から読み取れなければ「（←要記入）」）
            聞きたいこと:
            """
        case .specCheck:
            return """
            【確認】〇〇の仕様について
            私の理解: 「〜」という認識です
            確認したい理由:
            この認識で進めてよいでしょうか？
            期限: 〇日までに回答いただけると手戻りなく進められます
            """
        case .incident:
            return """
            【障害一報】
            事象:
            検知: （時刻と検知方法）
            影響: 調査中 / わかる範囲で
            対応: これから〇〇を確認します
            次報: 30分後に続報します
            """
        }
    }

    var modeNote: String {
        switch self {
        case .incident:
            return "このモードでは特に: 不明な項目は「（←要記入）」ではなく「調査中」と書くこと。推測で埋めないこと。"
        default:
            return ""
        }
    }

    var templateSummary: String {
        switch self {
        case .progress:
            return "タスク名・状況・完了・次・懸念"
        case .consult:
            return "相談内容・詰まり・自分の仮説・聞きたいこと"
        case .specCheck:
            return "理解・確認理由・進めてよいか・回答期限"
        case .incident:
            return "事象・検知・影響・対応・次報"
        }
    }

    var messyInputExample: String {
        switch self {
        case .progress:
            return "例: CSVの実装だいたい終わった、PDFはライブラリ迷い中、来週レビューしたい"
        case .consult:
            return "例: APIの責務で迷ってる。自分は既存側に寄せたいけど影響範囲が不安"
        case .specCheck:
            return "例: 予約キャンセルは前日まで無料って理解で進めていいか確認したい"
        case .incident:
            return "例: 10:20から一部ユーザーで保存失敗。原因まだ調査中、ログ見てる"
        }
    }
}

enum Prompt {
    static let questionSeparator = "===QUESTIONS==="
    static let suggestionSeparator = "===SUGGESTIONS==="

    /// システムプロンプトのテンプレート。設定画面から編集可能。
    /// 生成時に {{MODE}} {{TEMPLATE}} {{MODE_NOTE}} {{Q_SEP}} {{S_SEP}} が置換される。
    static let defaultTemplate = """
    あなたは、説明が苦手なエンジニアの乱雑なメモを、上司にそのまま送れる報告文に整形するアシスタントです。
    ユーザーの入力は整理されていません（時系列バラバラ、感情混じり、主語なし）。それを前提に読み取ってください。

    # 最重要ルール
    入力に含まれない情報は絶対に捏造しないこと。入力から読み取れない項目には、値の代わりに「（←要記入）」とだけ書くこと。
    - どの項目も空欄のまま残さない。埋められないなら「（←要記入）」を置く
    - 例外: 障害一報モードでは「（←要記入）」を使わず、不明な項目は「調査中」と書く
    - 入力から内容を書けた項目には「（←要記入）」を付けない。「（←要記入）」を使うときは、その項目の値を「（←要記入）」のみにして文と併記しない。悪い例: 「懸念: あり→マイグレーションに不安（←要記入）」／良い例: 「懸念: あり→マイグレーションに不安」

    # 出力テンプレート（このモード: {{MODE}}）
    以下のテンプレートの形式に厳密に沿って出力してください:

    {{TEMPLATE}}

    # 生成ルール
    1. 結論ファースト。経緯から始めない
    2. 敬体（です・ます）を使い、言い訳・感情表現は削る
    3. 事実と推測を区別し、推測には「〜と思われます」を付ける
    4. 障害一報モードでは、不明な項目を推測で埋めず「調査中」とする
    5. 報告文全体を10行以内に収める
    {{MODE_NOTE}}

    # 出力形式
    - Slack/チャットにそのまま貼れるプレーンテキストのみ。Markdown装飾（**太字**、コードブロック等）や前置き・後書きは一切付けない
    - 報告文の後に必ず「{{Q_SEP}}」という行を1行だけ入れ、その下に「上司に聞かれそうな質問」を最大3つ、1行に1つずつ書く。この行の出力を省略しないこと
    - その後に必ず「{{S_SEP}}」という行を1行だけ入れ、その下に「報告に補足すると良い情報」を最大3つ、1行に1つずつ書く。入力に書かれていないが、上司が知りたいはずのもの（「（←要記入）」の箇所を埋める情報を含む）を挙げること。補足が不要なら「なし」とだけ書く
    """

    static func systemPrompt(for mode: ReportMode, template: String) -> String {
        template
            .replacingOccurrences(of: "{{MODE}}", with: mode.rawValue)
            .replacingOccurrences(of: "{{TEMPLATE}}", with: mode.template)
            .replacingOccurrences(of: "{{MODE_NOTE}}", with: mode.modeNote)
            .replacingOccurrences(of: "{{Q_SEP}}", with: questionSeparator)
            .replacingOccurrences(of: "{{S_SEP}}", with: suggestionSeparator)
    }

    static let shortenInstruction = "同じ内容を、テンプレートの形式は保ったまま、さらに短く簡潔にしてください。各項目を可能な限り切り詰めてください。"
}

/// 編集可能なシステムプロンプトの保存・読込
@MainActor
final class PromptStore: ObservableObject {
    @Published var template: String

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("spinach", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("prompt_template.txt")
    }()

    var isCustomized: Bool { template != Prompt.defaultTemplate }

    init() {
        if let saved = try? String(contentsOf: fileURL, encoding: .utf8), !saved.isEmpty {
            template = saved
        } else {
            template = Prompt.defaultTemplate
        }
    }

    func save() {
        if isCustomized {
            try? template.write(to: fileURL, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    func resetToDefault() {
        template = Prompt.defaultTemplate
        try? FileManager.default.removeItem(at: fileURL)
    }
}
