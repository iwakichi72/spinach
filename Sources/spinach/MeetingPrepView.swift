import SwiftUI
import AppKit

// MARK: - 会議機能の状態管理

@MainActor
final class MeetingState: ObservableObject {
    // 会議準備（F-6）
    @Published var prepInput = MeetingPrepInput()
    @Published var prepResult: MeetingPrepResult?
    @Published var progress: String?          // nil なら非生成中
    @Published var errorMessage: DisplayError?

    // 質疑練習（F-7）
    @Published var practiceLog: PracticeLog?
    @Published var strictness: Strictness = .normal
    @Published var isWaitingReply = false
    @Published var practiceError: DisplayError?
    @Published var practiceFinished = false

    let store = MeetingStore()
    let phraseStore = PhraseStore()
    static let maxQuestions = 10

    private var practiceMessages: [ChatMessage] = []
    private var prepTask: Task<Void, Never>?
    private var practiceTask: Task<Void, Never>?

    var canGeneratePrep: Bool {
        !prepInput.purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prepInput.materials.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && progress == nil
    }

    // MARK: 会議準備の生成（アジェンダ→台本は逐次、問答4象限は並列）

    /// クリックと同じフレームで進捗を出すため、同期でフラグを立ててから Task を張る
    func startPrep(model: String) {
        guard canGeneratePrep, !model.isEmpty else { return }
        progress = "準備を開始しています…"
        errorMessage = nil
        prepTask = Task {
            await generatePrep(model: model)
            prepTask = nil
        }
    }

    func cancelPrep() {
        prepTask?.cancel()
    }

    private func generatePrep(model: String) async {
        let input = prepInput
        var result = MeetingPrepResult(id: UUID(), date: Date(), input: input,
                                       agenda: "", script: "", qaItems: [])
        prepResult = nil
        do {
            progress = "アジェンダを生成中… (1/3)"
            result.agenda = try await OllamaClient.chat(model: model, messages: MeetingPrompts.agendaMessages(input: input))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            prepResult = result

            progress = "説明台本を生成中… (2/3)"
            result.script = try await OllamaClient.chat(model: model, messages: MeetingPrompts.scriptMessages(input: input, agenda: result.agenda))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            prepResult = result

            progress = "想定問答を生成中… (3/3・完了 0/4)"
            // 注: Ollama 側が単一GPUで OLLAMA_NUM_PARALLEL 未設定の場合はサーバー側で直列化される
            var byQuadrant: [QAQuadrant: [QAItem]] = [:]
            try await withThrowingTaskGroup(of: (QAQuadrant, [QAItem]).self) { group in
                for quadrant in QAQuadrant.allCases {
                    group.addTask {
                        let content = try await OllamaClient.chat(model: model, messages: MeetingPrompts.qaMessages(input: input, quadrant: quadrant))
                        return (quadrant, MeetingPrompts.parseQA(content, quadrant: quadrant))
                    }
                }
                var done = 0
                for try await (quadrant, items) in group {
                    done += 1
                    byQuadrant[quadrant] = items
                    // 到着順は非決定なので、常に象限の定義順へ正規化して反映する
                    result.qaItems = QAQuadrant.allCases.flatMap { byQuadrant[$0] ?? [] }
                    prepResult = result
                    progress = "想定問答を生成中… (3/3・完了 \(done)/4)"
                }
            }
            store.addPrep(result)
        } catch is CancellationError {
            // ユーザーキャンセル: 生成済みの部分結果は残し、エラーは表示しない
        } catch {
            errorMessage = DisplayError(error)
        }
        progress = nil
    }

    // MARK: 質疑練習

    func beginPractice(model: String, prep: MeetingPrepResult) {
        guard !isWaitingReply, !model.isEmpty else { return }
        practiceError = nil
        practiceFinished = false
        practiceLog = PracticeLog(id: UUID(), date: Date(), prepId: prep.id,
                                  prepPurpose: prep.input.purpose,
                                  strictness: strictness, turns: [], summary: nil)
        practiceMessages = [
            ChatMessage(role: "system", content: MeetingPrompts.practiceSystemPrompt(prep: prep, strictness: strictness)),
            ChatMessage(role: "user", content: MeetingPrompts.firstQuestionInstruction),
        ]
        isWaitingReply = true
        practiceTask = Task {
            await requestFirstQuestion(model: model)
            practiceTask = nil
        }
    }

    private func requestFirstQuestion(model: String) async {
        do {
            let content = try await OllamaClient.chat(model: model, messages: practiceMessages, temperature: 0.6)
            practiceMessages.append(ChatMessage(role: "assistant", content: content))
            // 初回はフィードバックなし。separator付きで返ってきた場合も質問部分を採用
            let (head, next, _) = MeetingPrompts.parsePracticeReply(content)
            practiceLog?.turns.append(PracticeTurn(id: UUID(), question: next ?? head, userAnswer: nil, feedback: nil))
        } catch is CancellationError {
            practiceLog = nil
        } catch {
            practiceError = DisplayError(error)
            practiceLog = nil
        }
        isWaitingReply = false
    }

    func sendAnswer(model: String, _ answer: String) {
        guard var log = practiceLog, !isWaitingReply, !practiceFinished,
              let lastIndex = log.turns.indices.last, log.turns[lastIndex].userAnswer == nil else { return }
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        practiceError = nil
        log.turns[lastIndex].userAnswer = trimmed
        practiceLog = log

        let isFinalTurn = log.turns.count >= Self.maxQuestions
        let userContent = isFinalTurn ? MeetingPrompts.finalTurnInstruction(answer: trimmed) : trimmed
        practiceMessages.append(ChatMessage(role: "user", content: userContent))

        isWaitingReply = true
        practiceTask = Task {
            await requestReply(model: model, log: log, lastIndex: lastIndex, isFinalTurn: isFinalTurn)
            practiceTask = nil
        }
    }

    private func requestReply(model: String, log: PracticeLog, lastIndex: Int, isFinalTurn: Bool) async {
        var log = log
        do {
            let content = try await OllamaClient.chat(model: model, messages: practiceMessages, temperature: 0.6)
            practiceMessages.append(ChatMessage(role: "assistant", content: content))
            let (feedback, next, summary) = MeetingPrompts.parsePracticeReply(content)
            log.turns[lastIndex].feedback = feedback
            if let summary {
                log.summary = summary
                practiceFinished = true
                store.addLog(log)
            } else if let next, !isFinalTurn {
                log.turns.append(PracticeTurn(id: UUID(), question: next, userAnswer: nil, feedback: nil))
            }
            // next も summary も無い（separator欠落）場合はフィードバックだけ表示し、
            // UI の「次の質問へ」ボタンから continuePractice で継続する
            practiceLog = log
        } catch is CancellationError {
        } catch {
            practiceError = DisplayError(error)
        }
        isWaitingReply = false
    }

    /// separator欠落などで次の質問/総評が取れなかったときの継続手段
    func requestContinue(model: String) {
        guard practiceLog != nil, !isWaitingReply, !practiceFinished else { return }
        let needsSummary = (practiceLog?.turns.count ?? 0) >= Self.maxQuestions
        let instruction = needsSummary
            ? "「\(MeetingPrompts.summarySeparator)」という行の下に、練習全体の総評（良かった点2つ / 直す点2つ / 持ち帰り判断の精度）を書いてください。"
            : "次の質問を1つだけしてください。"
        practiceMessages.append(ChatMessage(role: "user", content: instruction))
        isWaitingReply = true
        practiceTask = Task {
            await requestContinuation(model: model, needsSummary: needsSummary)
            practiceTask = nil
        }
    }

    private func requestContinuation(model: String, needsSummary: Bool) async {
        guard var log = practiceLog else { isWaitingReply = false; return }
        do {
            let content = try await OllamaClient.chat(model: model, messages: practiceMessages, temperature: 0.6)
            practiceMessages.append(ChatMessage(role: "assistant", content: content))
            let (head, next, summary) = MeetingPrompts.parsePracticeReply(content)
            if needsSummary {
                log.summary = summary ?? head
                practiceFinished = true
                store.addLog(log)
            } else {
                log.turns.append(PracticeTurn(id: UUID(), question: next ?? head, userAnswer: nil, feedback: nil))
            }
            practiceLog = log
        } catch is CancellationError {
        } catch {
            practiceError = DisplayError(error)
        }
        isWaitingReply = false
    }

    func resetPractice() {
        practiceTask?.cancel()
        practiceLog = nil
        practiceMessages = []
        practiceFinished = false
        practiceError = nil
        isWaitingReply = false
    }
}

// MARK: - 会議準備画面（F-6）

struct MeetingPrepView: View {
    @ObservedObject var meeting: MeetingState
    let models: [String]
    @Binding var selectedModel: String
    var isLoadingModels = false
    var onRetryModels: (() -> Void)?

    @State private var agendaExpanded = true
    @State private var scriptExpanded = true
    @State private var qaExpanded = true
    @State private var showQAHelp = false

    var body: some View {
        HSplitView {
            inputForm
                .frame(minWidth: 360, idealWidth: 420)
            outputPane
                .frame(minWidth: 400)
        }
    }

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("会議の目的（必須）")
                .font(Theme.Fonts.fieldLabel)
                .foregroundStyle(.secondary)
            TextField("例: 新機能の設計レビュー", text: $meeting.prepInput.purpose)
                .textFieldStyle(.roundedBorder)

            Text("参加者と立場")
                .font(Theme.Fonts.fieldLabel)
                .foregroundStyle(.secondary)
            PlaceholderTextEditor(text: $meeting.prepInput.participants,
                                  placeholder: "例: 上司、他チームリーダー2名")
                .frame(height: 60)

            Text("説明したい内容・プロジェクト資料（必須）")
                .font(Theme.Fonts.fieldLabel)
                .foregroundStyle(.secondary)
            PlaceholderTextEditor(text: $meeting.prepInput.materials,
                                  placeholder: "資料やメモをそのまま貼り付けてください。整理されていなくていいです")

            HStack {
                if meeting.progress != nil {
                    Button(role: .cancel) {
                        meeting.cancelPrep()
                    } label: {
                        Label("キャンセル", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        meeting.startPrep(model: selectedModel)
                    } label: {
                        Label("準備する", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .disabled(!meeting.canGeneratePrep || selectedModel.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                }

                ModelPicker(selection: $selectedModel, models: models,
                            isLoading: isLoadingModels, onRetry: onRetryModels)
            }
        }
        .padding(Theme.Spacing.md)
    }

    private var outputPane: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("準備結果")
                    .font(.headline)
                Spacer()
                if let progress = meeting.progress {
                    ProgressView()
                        .controlSize(.small)
                    Text(progress)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(.secondary)
                } else if let result = meeting.prepResult {
                    CopyButton(text: result.fullText, label: "すべてコピー")
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button {
                        MarkdownExport.save(markdown: MarkdownExport.markdown(for: result),
                                            suggestedName: "meeting-prep-\(MarkdownExport.fileDateString(result.date)).md")
                    } label: {
                        Label("書き出し", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Markdown ファイルとして保存します")
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    if let error = meeting.errorMessage {
                        ErrorBanner(message: error.message, hint: error.hint)
                    }

                    if let result = meeting.prepResult {
                        if !result.unresolvedQAItems.isEmpty {
                            unresolvedChecklist(result)
                        }
                        if !result.agenda.isEmpty {
                            section(title: "アジェンダ", icon: "list.bullet.clipboard",
                                    copyText: result.agenda, isExpanded: $agendaExpanded) {
                                Text(result.agenda)
                                    .font(Theme.Fonts.body)
                                    .textSelection(.enabled)
                            }
                        }
                        if !result.script.isEmpty {
                            section(title: "説明台本（30秒版 / 3分版）", icon: "text.bubble",
                                    copyText: result.script, isExpanded: $scriptExpanded) {
                                Text(result.script)
                                    .font(Theme.Fonts.body)
                                    .textSelection(.enabled)
                            }
                        }
                        if !result.qaItems.isEmpty {
                            section(title: "想定問答集（\(result.qaItems.count)問）", icon: "questionmark.bubble",
                                    copyText: result.qaText, isExpanded: $qaExpanded,
                                    accessory: { qaHelpButton }) {
                                qaList(result)
                            }
                        }
                    } else if meeting.progress == nil && meeting.errorMessage == nil {
                        EmptyStateView(icon: "list.bullet.clipboard",
                                       title: "左に会議の情報を入れて「準備する」",
                                       message: "アジェンダ・説明台本・想定問答集をまとめて生成します")
                    }
                }
                .padding(.vertical, Theme.Spacing.xs)
            }
        }
        .padding(Theme.Spacing.md)
    }

    /// 想定問答集の凡例（危険マーカーとバッジの意味）。ツールチップだけでは気づけないため Popover で常設する
    private var qaHelpButton: some View {
        Button {
            showQAHelp = true
        } label: {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showQAHelp, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Label("凡例", systemImage: "info.circle")
                    .font(Theme.Fonts.sectionTitle)
                HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.Colors.danger)
                    Text("赤い「（←要記入）」は、資料から答えが作れなかった危険箇所です。会議前に必ず自分で埋めてください。")
                        .font(Theme.Fonts.caption)
                }
                HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                    Text("即答可")
                        .font(Theme.Fonts.badge)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.green.opacity(0.18))
                        .clipShape(Capsule())
                    Text("その場で答えてよい想定の質問です。")
                        .font(Theme.Fonts.caption)
                }
                HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                    Text("持ち帰り推奨")
                        .font(Theme.Fonts.badge)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .clipShape(Capsule())
                    Text("その場で答えず「持ち帰って確認します」と宣言すべき質問です（数値の正確性・他者の領域・影響範囲が未調査のもの）。")
                        .font(Theme.Fonts.caption)
                }
            }
            .padding(Theme.Spacing.lg)
            .frame(width: 340)
        }
        .help("想定問答集の見方")
        .accessibilityLabel("想定問答集の見方")
    }

    private func section<Content: View, Accessory: View>(
        title: String, icon: String, copyText: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    withAnimation { isExpanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                        Label(title, systemImage: icon)
                            .font(Theme.Fonts.sectionTitle)
                    }
                }
                .buttonStyle(.plain)
                accessory()
                Spacer()
                CopyButton(text: copyText)
                    .controlSize(.small)
            }
            if isExpanded.wrappedValue {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .panelCard()
    }

    private func section<Content: View>(title: String, icon: String, copyText: String,
                                        isExpanded: Binding<Bool>,
                                        @ViewBuilder content: () -> Content) -> some View {
        section(title: title, icon: icon, copyText: copyText, isExpanded: isExpanded,
                accessory: { EmptyView() }, content: content)
    }

    private func unresolvedChecklist(_ result: MeetingPrepResult) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Label("会議前に埋めること（\(result.unresolvedQAItems.count)件）",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(Theme.Fonts.sectionTitle)
                    .foregroundStyle(Theme.Colors.danger)
                Spacer()
                CopyButton(text: result.unresolvedChecklistText)
                    .controlSize(.small)
            }

            ForEach(result.unresolvedQAItems) { item in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("[\(item.quadrant.rawValue)] \(item.question)")
                        .font(.system(size: 13, weight: .semibold))
                        .textSelection(.enabled)
                    Text(item.answerDraft)
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.danger)
                        .textSelection(.enabled)
                }
                .padding(Theme.Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Colors.dangerBG)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
            }
        }
        .panelCard(background: Theme.Colors.warningBG)
    }

    private func qaList(_ result: MeetingPrepResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(QAQuadrant.allCases) { quadrant in
                let items = result.qaItems.filter { $0.quadrant == quadrant }
                if !items.isEmpty {
                    Text("◆ \(quadrant.rawValue)")
                        .font(Theme.Fonts.quadrantTitle)
                        .foregroundStyle(.secondary)
                    ForEach(items) { item in
                        qaRow(item)
                    }
                }
            }
        }
    }

    private func qaRow(_ item: QAItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .top) {
                Text("Q: \(item.question)")
                    .font(.system(size: 13, weight: .semibold))
                    .textSelection(.enabled)
                Spacer()
                Text(item.readiness.rawValue)
                    .font(Theme.Fonts.badge)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((item.readiness == .immediate ? Color.green : Color.orange).opacity(0.18))
                    .clipShape(Capsule())
                    .help(item.readiness == .immediate
                          ? "その場で答えてよい想定の質問です"
                          : "その場で答えず「持ち帰って確認します」と宣言すべき質問です（数値の正確性・他者の領域・影響範囲が未調査）")
            }
            HStack(alignment: .top, spacing: Theme.Spacing.xs) {
                if item.needsFill {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.danger)
                        .padding(.top, 1)
                        .help("資料から答えが作れなかった箇所です。会議前に必ず自分で埋めてください。")
                }
                Text("A: \(item.answerDraft)")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(item.needsFill ? Theme.Colors.danger : Color.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.needsFill ? Theme.Colors.dangerBG : Theme.Colors.inputBG.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
    }
}
