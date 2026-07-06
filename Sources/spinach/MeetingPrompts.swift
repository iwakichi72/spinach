import Foundation

/// 会議準備・質疑練習のプロンプト定数とレスポンスパーサ。
/// 既存の報連相プロンプト（PromptStore で編集可能）とは独立に、定数として持つ。
enum MeetingPrompts {
    static let nextSeparator = "===NEXT==="
    static let summarySeparator = "===SUMMARY==="

    /// 全プロンプト共通の生成ルール
    static let commonRules = """
    # 共通ルール
    - 結論ファースト。経緯や前置きから始めない
    - 入力資料に含まれない情報は絶対に捏造しないこと。資料から書けない箇所は「（←要記入）」を置く
    - 事実と推測を区別し、推測には「〜と思われます」を付ける
    - Slack/ドキュメントにそのまま貼れるプレーンテキストのみ。Markdown装飾（**太字**、コードブロック等）や前置き・後書きは一切付けない
    """

    /// 持ち帰り推奨の判断基準（問答生成と練習フィードバックで共用）
    static let takeBackCriteria = """
    「持ち帰り推奨」の判断基準（いずれかに該当したら持ち帰り推奨）:
    (1) 数値の正確性が問われる
    (2) 他者の担当領域
    (3) 影響範囲が未調査
    """

    private static func inputBlock(_ input: MeetingPrepInput) -> String {
        """
        # 会議の目的
        \(input.purpose)

        # 参加者と立場
        \(input.participants)

        # 資料（整理されていないメモ。ここに書かれた情報だけを使うこと）
        \(input.materials)
        """
    }

    // MARK: - F-6 会議準備（3セクション）

    static func agendaMessages(input: MeetingPrepInput) -> [ChatMessage] {
        let system = """
        あなたは、説明が苦手なエンジニアの会議準備を手伝うアシスタントです。
        乱雑な資料から、会議前に参加者へ事前共有できるアジェンダを作ってください。

        # 出力形式（この順で、プレーンテキストのみ）
        ゴール: この会議で決めたいこと（1〜2行）

        ■ 議題名（資料から読み取れる範囲で3〜5個）
        結論案: 提案したい結論（1〜2文）
        補足: 判断に必要な補足情報（1〜2文。なければ「なし」）

        \(commonRules)
        """
        return [ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: inputBlock(input))]
    }

    static func scriptMessages(input: MeetingPrepInput, agenda: String) -> [ChatMessage] {
        let system = """
        あなたは、説明が苦手なエンジニアの会議準備を手伝うアシスタントです。
        資料とアジェンダから、口頭で読み上げる説明台本を作ってください。

        # 出力形式（2ブロックのみ、プレーンテキスト）
        【30秒版】
        （冒頭で全体像を伝える台本。結論→理由→お願いしたいこと の順）

        【3分版】
        （議題ごとに詳しく説明する台本。各議題も結論から）

        # 台本のルール
        - 話し言葉（です・ます）。1文を短くする。書き言葉の硬い表現は使わない
        \(commonRules)
        """
        let user = inputBlock(input) + "\n\n# 作成済みアジェンダ\n" + agenda
        return [ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: user)]
    }

    static func qaMessages(input: MeetingPrepInput, quadrant: QAQuadrant) -> [ChatMessage] {
        let system = """
        あなたは、説明が苦手なエンジニアの会議準備を手伝うアシスタントです。
        参加者がこの会議で聞いてきそうな質問を「\(quadrant.rawValue)」の観点でちょうど5問作り、それぞれに回答ドラフトを付けてください。

        # 出力形式
        各問は必ず次の3行だけで構成し、問と問の間に空行を1つ入れる。他のテキストは一切出力しない:
        Q: 質問文
        A: 回答ドラフト（1〜3文）
        J: 即答可

        - J行は「J: 即答可」または「J: 持ち帰り推奨」のどちらかのみ
        - \(takeBackCriteria)
        - 最重要: 資料から答えが作れない質問の場合、A行は正確に「A: （←要記入）ここが答えられないと危険」とだけ書く。もっともらしい回答を捏造してはいけない
        - A行に「資料に記載がありません」「不明です」「〜は見積もれていません」「回答できません」のような説明文を書くのも禁止。答えが資料から作れないなら、その説明の代わりに必ず「A: （←要記入）ここが答えられないと危険」とだけ書く
        - A行に回答を書いてよいのは、資料に書かれた事実か、資料から素直に導ける推測（「〜と思われます」付き）だけ
        \(commonRules)
        """
        return [ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: inputBlock(input))]
    }

    // MARK: - F-7 質疑練習

    static func practiceSystemPrompt(prep: MeetingPrepResult, strictness: Strictness) -> String {
        let attitude: String
        switch strictness {
        case .normal:
            attitude = "- 態度: 普通。回答を素直に受け取り、次の質問に進む"
        case .mean:
            attitude = """
            - 態度: 意地悪。数字の根拠を突っ込む、回答の曖昧な箇所を1回だけ追撃する。ただし人格批判や嘲笑はしない
            """
        }
        return """
        あなたはこれから行われる会議の参加者役です。発表者（ユーザー）の質疑応答の練習相手になってください。

        # 会議のコンテキスト
        ## アジェンダ
        \(prep.agenda)

        ## 想定問答集
        \(prep.qaText)

        # 進め方
        - 質問は必ず1つずつ。一度に複数聞かない
        - 想定問答集の質問を軸に（7割）、たまに想定問答にない予測外の質問も混ぜる（3割）
        \(attitude)

        # ユーザーの回答を受けたら
        まずフィードバックを3行以内で書く:
        1. 結論から言えているか「○」または「×」＋修正例を1文
        2. その質問は「即答」すべきだったか「持ち帰り」にすべきだったか、ユーザーの判断は適切だったか
        \(takeBackCriteria)
        説教しない。直し方だけ示す。

        フィードバックの後、必ず「\(nextSeparator)」という行を1行だけ置き、その下に次の質問を1つ書く。

        # 出力
        プレーンテキストのみ。Markdown装飾や前置きは付けない。
        """
    }

    static let firstQuestionInstruction = "練習を開始します。最初の質問を1つだけしてください。質問以外の文（挨拶・前置き）は書かないでください。"

    static func finalTurnInstruction(answer: String) -> String {
        """
        \(answer)

        （これが10問目の回答です。フィードバックの後、「\(nextSeparator)」の代わりに「\(summarySeparator)」という行を1行だけ置き、その下に練習全体の総評を書いてください: 良かった点2つ / 直す点2つ / 持ち帰り判断の精度（適切だった回数の所感1〜2文））
        """
    }

    // MARK: - パーサ

    static let dangerMarker = "（←要記入）ここが答えられないと危険"

    /// モデルがマーカーを崩して「資料に記載がありません」等の説明文で逃げた場合に、
    /// 定型マーカーへ正規化するための非回答パターン（最重要要件の安全網）
    private static let unanswerablePatterns = [
        "（←要記入）", "答えられないと危険",
        "記載がありません", "記載はありません", "記載されていません", "資料に記載", "資料には記載",
        "書かれていません", "回答できません", "判断できません", "導ける情報はありません",
        "情報が欠落", "見積もれていません", "不明です", "未確定です", "確認できません",
    ]

    /// 「Q:/A:/J:」の3行組を QAItem に変換。行頭記号や5問未満、J欠落を許容する
    static func parseQA(_ content: String, quadrant: QAQuadrant) -> [QAItem] {
        var items: [QAItem] = []
        var question: String?
        var answer: String?
        var readiness: AnswerReadiness?

        func flush() {
            guard let q = question, !q.isEmpty else { return }
            var draft = answer ?? dangerMarker
            if unanswerablePatterns.contains(where: draft.contains) {
                draft = dangerMarker
            }
            let r = draft.contains("（←要記入）") ? .takeBack : (readiness ?? .immediate)
            items.append(QAItem(id: UUID(), quadrant: quadrant, question: q, answerDraft: draft, readiness: r))
            question = nil; answer = nil; readiness = nil
        }

        for rawLine in content.split(separator: "\n") {
            // 「1. 」「- 」などの行頭記号を除去してからプレフィクス判定
            let line = rawLine.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"^([0-9]+[.)、]|[-・*])\s*"#, with: "", options: .regularExpression)
            if line.hasPrefix("Q:") || line.hasPrefix("Q：") {
                flush()
                question = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("A:") || line.hasPrefix("A：") {
                answer = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("J:") || line.hasPrefix("J：") {
                readiness = line.contains("持ち帰り") ? .takeBack : .immediate
            }
        }
        flush()
        return Array(items.prefix(5))
    }

    /// 練習の応答を「フィードバック / 次の質問 / 総評」に分割。separator欠落時は全文をフィードバック扱い。
    /// モデルが「== next ==」のように崩した場合も SeparatorSplitter が行単位で吸収する
    static func parsePracticeReply(_ content: String) -> (feedback: String, nextQuestion: String?, summary: String?) {
        let (beforeSummary, summary) = SeparatorSplitter.split(content, at: "SUMMARY")
        if let summary, !summary.isEmpty {
            return (beforeSummary, nil, summary)
        }
        let (feedback, next) = SeparatorSplitter.split(content, at: "NEXT")
        if let next, !next.isEmpty {
            return (feedback, next, nil)
        }
        return (content.trimmingCharacters(in: .whitespacesAndNewlines), nil, nil)
    }
}
