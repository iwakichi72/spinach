import XCTest
@testable import spinach

/// セパレータ解析（レポート・練習応答・想定問答）の回帰テスト。
/// モデル出力の揺れ（前後空白・小文字・全角＝・末尾コロン）への寛容さを固定する。
final class ParserTests: XCTestCase {

    // MARK: SeparatorSplitter

    func testSeparatorKeywordExactMatch() {
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "===NEXT==="), "NEXT")
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "===SUMMARY==="), "SUMMARY")
    }

    func testSeparatorKeywordTolerantVariants() {
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "== NEXT =="), "NEXT")
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "  === next ===  "), "NEXT")
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "===NEXT===:"), "NEXT")
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "＝＝＝NEXT＝＝＝"), "NEXT")
        XCTAssertEqual(SeparatorSplitter.separatorKeyword(of: "==== QUESTIONS ===="), "QUESTIONS")
    }

    func testSeparatorKeywordRejectsNonSeparators() {
        XCTAssertNil(SeparatorSplitter.separatorKeyword(of: "====="))                  // キーワードなし
        XCTAssertNil(SeparatorSplitter.separatorKeyword(of: "=NEXT="))                  // = が足りない
        XCTAssertNil(SeparatorSplitter.separatorKeyword(of: "NEXT"))
        XCTAssertNil(SeparatorSplitter.separatorKeyword(of: "本文に===NEXT===を含む行"))
    }

    func testSplitFindsFirstSeparator() {
        let content = "前半\n===NEXT===\n後半1\n===NEXT===\n後半2"
        let (head, tail) = SeparatorSplitter.split(content, at: "NEXT")
        XCTAssertEqual(head, "前半")
        XCTAssertEqual(tail, "後半1\n===NEXT===\n後半2")
    }

    func testSplitWithoutSeparatorReturnsNilTail() {
        let (head, tail) = SeparatorSplitter.split("本文のみ", at: "NEXT")
        XCTAssertEqual(head, "本文のみ")
        XCTAssertNil(tail)
    }

    // MARK: parsePracticeReply

    func testPracticeReplyWithNext() {
        let (feedback, next, summary) = MeetingPrompts.parsePracticeReply(
            "○ 結論から言えています\n===NEXT===\n次の質問です")
        XCTAssertEqual(feedback, "○ 結論から言えています")
        XCTAssertEqual(next, "次の質問です")
        XCTAssertNil(summary)
    }

    func testPracticeReplyWithTolerantNext() {
        let (feedback, next, summary) = MeetingPrompts.parsePracticeReply(
            "フィードバック\n== next == \n質問")
        XCTAssertEqual(feedback, "フィードバック")
        XCTAssertEqual(next, "質問")
        XCTAssertNil(summary)
    }

    func testPracticeReplyWithSummary() {
        let (feedback, next, summary) = MeetingPrompts.parsePracticeReply(
            "最後のフィードバック\n===SUMMARY===\n総評です")
        XCTAssertEqual(feedback, "最後のフィードバック")
        XCTAssertNil(next)
        XCTAssertEqual(summary, "総評です")
    }

    func testPracticeReplySummaryTakesPrecedence() {
        let (_, next, summary) = MeetingPrompts.parsePracticeReply(
            "FB\n===SUMMARY===\n総評\n===NEXT===\n続き")
        XCTAssertNil(next)
        XCTAssertNotNil(summary)
    }

    func testPracticeReplyMissingSeparator() {
        let (feedback, next, summary) = MeetingPrompts.parsePracticeReply("全文フィードバック扱い")
        XCTAssertEqual(feedback, "全文フィードバック扱い")
        XCTAssertNil(next)
        XCTAssertNil(summary)
    }

    // MARK: OllamaClient.parse（レポート）

    func testReportParseFullOutput() {
        let content = """
        【進捗】タスクA
        状況: 順調

        ===QUESTIONS===
        1. 期限はいつですか
        - リスクはありますか

        ===SUGGESTIONS===
        ・完了予定日
        なし
        """
        let result = OllamaClient.parse(content)
        XCTAssertTrue(result.report.hasPrefix("【進捗】タスクA"))
        XCTAssertFalse(result.report.contains("==="))
        XCTAssertEqual(result.questions, ["期限はいつですか", "リスクはありますか"])
        XCTAssertEqual(result.suggestions, ["完了予定日"])   // 「なし」は除外
    }

    func testReportParseTolerantSeparators() {
        let content = "報告文\n== questions ==\n質問1\n=== SUGGESTIONS === :\n補足1"
        let result = OllamaClient.parse(content)
        XCTAssertEqual(result.report, "報告文")
        XCTAssertEqual(result.questions, ["質問1"])
        XCTAssertEqual(result.suggestions, ["補足1"])
    }

    func testReportParseWithoutSeparators() {
        let result = OllamaClient.parse("報告文のみ")
        XCTAssertEqual(result.report, "報告文のみ")
        XCTAssertTrue(result.questions.isEmpty)
        XCTAssertTrue(result.suggestions.isEmpty)
    }

    func testReportParseSuggestionsStripFillMarker() {
        let content = "本文\n===QUESTIONS===\nQ1\n===SUGGESTIONS===\n完了予定日（←要記入）"
        let result = OllamaClient.parse(content)
        XCTAssertEqual(result.suggestions, ["完了予定日"])
    }

    func testReportParseLimitsToThreeItems() {
        let content = "本文\n===QUESTIONS===\nQ1\nQ2\nQ3\nQ4\nQ5"
        let result = OllamaClient.parse(content)
        XCTAssertEqual(result.questions.count, 3)
    }

    // MARK: parseQA（想定問答）

    func testParseQABasic() {
        let content = """
        Q: 工数はどのくらいですか
        A: 3人日と思われます
        J: 即答可

        Q: 他チームへの影響は
        A: （←要記入）ここが答えられないと危険
        J: 持ち帰り推奨
        """
        let items = MeetingPrompts.parseQA(content, quadrant: .tech)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].readiness, .immediate)
        XCTAssertFalse(items[0].needsFill)
        XCTAssertEqual(items[1].readiness, .takeBack)
        XCTAssertTrue(items[1].needsFill)
    }

    func testParseQANormalizesUnanswerablePatterns() {
        let content = "Q: コストは\nA: 資料に記載がありません\nJ: 即答可"
        let items = MeetingPrompts.parseQA(content, quadrant: .cost)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].answerDraft, MeetingPrompts.dangerMarker)
        XCTAssertEqual(items[0].readiness, .takeBack)  // 要記入なら持ち帰りに倒す
    }

    func testParseQAHandlesNumberingAndMissingJ() {
        let content = "1. Q: 質問\n2. A: 回答です"
        let items = MeetingPrompts.parseQA(content, quadrant: .risk)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].readiness, .immediate)
    }

    func testParseQALimitsToFive() {
        let content = (1...7).map { "Q: 質問\($0)\nA: 回答\($0)\nJ: 即答可" }.joined(separator: "\n\n")
        let items = MeetingPrompts.parseQA(content, quadrant: .schedule)
        XCTAssertEqual(items.count, 5)
    }

    // MARK: Product UI support

    func testMeetingPrepResultCollectsUnresolvedQAItems() {
        let unresolved = QAItem(id: UUID(), quadrant: .risk, question: "障害時の切り戻しは",
                                answerDraft: "（←要記入）ここが答えられないと危険",
                                readiness: .takeBack)
        let resolved = QAItem(id: UUID(), quadrant: .tech, question: "実装方式は",
                              answerDraft: "既存のジョブ基盤を使います",
                              readiness: .immediate)
        let result = MeetingPrepResult(id: UUID(), date: Date(), input: MeetingPrepInput(),
                                       agenda: "", script: "", qaItems: [resolved, unresolved])

        XCTAssertEqual(result.unresolvedQAItems.map(\.question), ["障害時の切り戻しは"])
        XCTAssertTrue(result.unresolvedChecklistText.contains("会議前に埋めること"))
        XCTAssertTrue(result.unresolvedChecklistText.contains("障害時の切り戻しは"))
    }

    func testStrictnessKeepsStoredRawValueButShowsSofterLabel() {
        XCTAssertEqual(Strictness.mean.rawValue, "意地悪")
        XCTAssertEqual(Strictness.mean.displayName, "厳しめ")
        XCTAssertEqual(Strictness.normal.displayName, "普通")
    }

    func testGenerationActionStatusExplainsDisabledReasons() {
        XCTAssertEqual(GenerationActionStatus(input: "", selectedModel: "qwen", isLoading: false).message,
                       "メモを入力すると整形できます")
        XCTAssertEqual(GenerationActionStatus(input: "作業メモ", selectedModel: "", isLoading: false).message,
                       "Ollamaモデルを選択してください")
        XCTAssertEqual(GenerationActionStatus(input: "作業メモ", selectedModel: "qwen", isLoading: true).message,
                       "整形中です")
        XCTAssertNil(GenerationActionStatus(input: "作業メモ", selectedModel: "qwen", isLoading: false).message)
    }
}
