import AppKit
import UniformTypeIdentifiers

/// 会議準備・練習ログの Markdown 書き出し
enum MarkdownExport {
    static func markdown(for prep: MeetingPrepResult) -> String {
        var sections: [String] = ["# 会議準備: \(prep.input.purpose)", "作成日: \(dateString(prep.date))"]
        if !prep.input.participants.isEmpty {
            sections.append("参加者: \(prep.input.participants)")
        }
        if !prep.agenda.isEmpty {
            sections.append("## アジェンダ\n\n\(prep.agenda)")
        }
        if !prep.script.isEmpty {
            sections.append("## 説明台本\n\n\(prep.script)")
        }
        if !prep.qaItems.isEmpty {
            var qa = "## 想定問答集\n"
            for quadrant in QAQuadrant.allCases {
                let items = prep.qaItems.filter { $0.quadrant == quadrant }
                guard !items.isEmpty else { continue }
                qa += "\n### \(quadrant.rawValue)\n\n"
                for item in items {
                    let danger = item.needsFill ? "（危険: 会議前に要記入）" : ""
                    qa += "- **Q:** \(item.question)\n  - **A:** \(item.answerDraft)\n  - 対応: \(item.readiness.rawValue)\(danger)\n"
                }
            }
            sections.append(qa.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    static func markdown(for log: PracticeLog) -> String {
        var sections: [String] = [
            "# 質疑練習ログ: \(log.prepPurpose)",
            "実施日: \(dateString(log.date)) / 厳しさ: \(log.strictness.displayName)",
        ]
        for (index, turn) in log.turns.enumerated() {
            var block = "## Q\(index + 1). \(turn.question)"
            if let answer = turn.userAnswer {
                block += "\n\n**回答:** \(answer)"
            }
            if let feedback = turn.feedback {
                block += "\n\n**フィードバック:** \(feedback)"
            }
            sections.append(block)
        }
        if let summary = log.summary {
            sections.append("## 総評\n\n\(summary)")
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// NSSavePanel で Markdown ファイルとして保存する
    @MainActor
    static func save(markdown: String, suggestedName: String) {
        let panel = NSSavePanel()
        if let mdType = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [mdType]
        }
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? markdown.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    static func fileDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
