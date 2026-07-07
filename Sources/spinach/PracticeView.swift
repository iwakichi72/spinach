import SwiftUI

// MARK: - 質疑練習画面（F-7 + F-8）

struct PracticeView: View {
    @ObservedObject var meeting: MeetingState
    let models: [String]
    @Binding var selectedModel: String
    var isLoadingModels = false
    var onRetryModels: (() -> Void)?
    var onOpenPrepTab: (() -> Void)?

    @State private var answerText = ""
    @State private var selectedPrepId: UUID?
    @State private var showPhraseEditor = false
    @State private var showPhraseHelp = false

    var body: some View {
        HSplitView {
            Group {
                if meeting.practiceLog == nil {
                    setupPane
                } else {
                    chatPane
                }
            }
            .frame(minWidth: 480)

            escapePhrasesPane
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 320)
        }
    }

    // MARK: 開始前: 準備結果の選択

    private var availablePreps: [MeetingPrepResult] {
        var preps = meeting.store.preps
        if let current = meeting.prepResult, !preps.contains(where: { $0.id == current.id }) {
            preps.insert(current, at: 0)
        }
        return preps
    }

    private var selectedPrep: MeetingPrepResult? {
        availablePreps.first { $0.id == selectedPrepId } ?? availablePreps.first
    }

    private var setupPane: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("質疑練習")
                .font(.headline)
            Text("会議準備の結果（アジェンダ＋想定問答）を選んで練習を始めます。AIが会議参加者役として質問を1つずつ投げ、回答ごとにフィードバックを返します。10問で総評が出ます。")
                .font(Theme.Fonts.caption)
                .foregroundStyle(.secondary)

            if availablePreps.isEmpty {
                EmptyStateView(icon: "list.bullet.clipboard",
                               title: "準備結果がまだありません",
                               message: "先に「会議準備」タブでアジェンダと想定問答を生成すると、ここで練習できます",
                               actionLabel: onOpenPrepTab != nil ? "会議準備タブへ" : nil,
                               action: onOpenPrepTab)
                Spacer()
            } else {
                Text("練習する会議")
                    .font(Theme.Fonts.fieldLabel)
                    .foregroundStyle(.secondary)
                List(availablePreps, selection: $selectedPrepId) { prep in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(prep.input.purpose)
                            .font(.system(size: 13, weight: .semibold))
                        Text(prep.date, format: .dateTime.month().day().hour().minute())
                            .font(Theme.Fonts.captionSmall)
                            .foregroundStyle(.secondary)
                    }
                    .tag(prep.id)
                }
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))

                Text("厳しさ")
                    .font(Theme.Fonts.fieldLabel)
                    .foregroundStyle(.secondary)
                Picker("厳しさ", selection: $meeting.strictness) {
                    ForEach(Strictness.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                .help(Strictness.allCases.map { "\($0.displayName): \($0.helpText)" }.joined(separator: " / "))

                HStack {
                    Button {
                        guard let prep = selectedPrep else { return }
                        meeting.beginPractice(model: selectedModel, prep: prep)
                    } label: {
                        if meeting.isWaitingReply {
                            HStack(spacing: Theme.Spacing.xs) {
                                ProgressView().controlSize(.small)
                                Text("最初の質問を準備中…")
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            Label("練習開始", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedPrep == nil || meeting.isWaitingReply || selectedModel.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)

                    ModelPicker(selection: $selectedModel, models: models,
                                isLoading: isLoadingModels, onRetry: onRetryModels)
                }

                if let error = meeting.practiceError {
                    ErrorBanner(message: error.message, hint: error.hint)
                }
                Spacer()
            }
        }
        .padding(Theme.Spacing.md)
    }

    // MARK: 練習中: チャット

    private var chatPane: some View {
        VStack(spacing: 0) {
            HStack {
                if let log = meeting.practiceLog {
                    Text("\(min(log.turns.count, MeetingState.maxQuestions))/\(MeetingState.maxQuestions)問目")
                        .font(.headline)
                    Text("厳しさ: \(log.strictness.displayName)")
                        .font(Theme.Fonts.captionSmall)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.Colors.badgeBG)
                        .clipShape(Capsule())
                }
                Spacer()
                Button("最初からやり直す") { meeting.resetPractice() }
                    .buttonStyle(.bordered)
                    .help("練習を中断してやり直します。応答待ちの間も押せます")
            }
            .padding(Theme.Spacing.md)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if let log = meeting.practiceLog {
                            ForEach(Array(log.turns.enumerated()), id: \.element.id) { index, turn in
                                questionBubble(number: index + 1, text: turn.question)
                                if let answer = turn.userAnswer {
                                    answerBubble(answer)
                                }
                                if let feedback = turn.feedback {
                                    feedbackBox(feedback)
                                }
                            }
                            if let summary = log.summary {
                                summaryCard(summary, log: log)
                            }
                        }
                        if meeting.isWaitingReply {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("考え中…")
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let error = meeting.practiceError {
                            ErrorBanner(message: error.message, hint: error.hint)
                        }
                        // separator欠落などで次の質問が来なかったときの継続手段（説明付きで目立たせる）
                        if needsContinueButton {
                            continueCard
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(Theme.Spacing.md)
                }
                .onChange(of: chatItemCount) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            Divider()

            if meeting.practiceFinished {
                HStack {
                    Text("練習おつかれさまでした。ログは保存済みです。")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let log = meeting.practiceLog {
                        Button {
                            MarkdownExport.save(markdown: MarkdownExport.markdown(for: log),
                                                suggestedName: "practice-log-\(MarkdownExport.fileDateString(log.date)).md")
                        } label: {
                            Label("ログを書き出し", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .help("練習ログを Markdown ファイルとして保存します")
                    }
                    Button("もう一度練習する") { meeting.resetPractice() }
                        .buttonStyle(.bordered)
                }
                .padding(Theme.Spacing.md)
            } else {
                HStack(alignment: .bottom, spacing: Theme.Spacing.sm) {
                    PlaceholderTextEditor(text: $answerText, placeholder: "回答を入力（結論から）")
                        .frame(height: 64)
                    Button {
                        let text = answerText
                        answerText = ""
                        meeting.sendAnswer(model: selectedModel, text)
                    } label: {
                        Label("回答する", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || meeting.isWaitingReply || !canAnswer)
                    .keyboardShortcut(.return, modifiers: .command)
                }
                .padding(Theme.Spacing.md)
            }
        }
    }

    private var canAnswer: Bool {
        meeting.practiceLog?.turns.last.map { $0.userAnswer == nil } ?? false
    }

    private var needsContinueButton: Bool {
        guard let log = meeting.practiceLog, !meeting.isWaitingReply, !meeting.practiceFinished,
              let last = log.turns.last else { return false }
        // 最後のターンが「回答・フィードバック済みなのに次の質問も総評も無い」状態
        return last.userAnswer != nil && last.feedback != nil
    }

    /// separator 欠落時のフォールバック。何が起きたか説明した上で継続ボタンを出す
    private var continueCard: some View {
        let wantsSummary = meeting.practiceLog.map { $0.turns.count >= MeetingState.maxQuestions } == true
        return HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.Colors.warning)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(wantsSummary
                     ? "AIの応答から総評を読み取れませんでした。"
                     : "AIの応答から次の質問を読み取れませんでした。")
                    .font(Theme.Fonts.caption)
                Button {
                    meeting.requestContinue(model: selectedModel)
                } label: {
                    Label(wantsSummary ? "総評をもらう" : "次の質問へ",
                          systemImage: "arrow.right.circle")
                }
                .buttonStyle(.bordered)
            }
        }
        .panelCard(background: Theme.Colors.warningBG)
    }

    private var chatItemCount: Int {
        guard let log = meeting.practiceLog else { return 0 }
        return log.turns.reduce(log.summary == nil ? 0 : 1) {
            $0 + 1 + ($1.userAnswer == nil ? 0 : 1) + ($1.feedback == nil ? 0 : 1)
        }
    }

    private func questionBubble(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "person.fill.questionmark")
                .foregroundStyle(Color.accentColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Q\(number)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(Theme.Fonts.body)
                    .textSelection(.enabled)
            }
            .padding(10)
            .background(Theme.Colors.accentBG)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, 60)
    }

    private func answerBubble(_ text: String) -> some View {
        Text(text)
            .font(Theme.Fonts.body)
            .textSelection(.enabled)
            .padding(10)
            .background(Theme.Colors.answerBG)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 60)
    }

    /// フィードバックは色＋アイコンで質問と視覚的に区別する
    private func feedbackBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.bubble")
                .foregroundStyle(Theme.Colors.warning)
                .padding(.top, 2)
            Text(text)
                .font(Theme.Fonts.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .panelCard(background: Theme.Colors.warningBG, padding: Theme.Spacing.sm)
        .padding(.trailing, 40)
    }

    private func summaryCard(_ text: String, log: PracticeLog) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("総評", systemImage: "flag.checkered")
                    .font(Theme.Fonts.sectionTitle)
                Spacer()
                Button {
                    MarkdownExport.save(markdown: MarkdownExport.markdown(for: log),
                                        suggestedName: "practice-log-\(MarkdownExport.fileDateString(log.date)).md")
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .controlSize(.small)
                .help("練習ログを Markdown ファイルとして保存します")
                CopyButton(text: text, compact: true)
                    .controlSize(.small)
            }
            Text(text)
                .font(Theme.Fonts.body)
                .textSelection(.enabled)
        }
        .panelCard(background: Theme.Colors.successBG, radius: Theme.Radius.large)
    }

    // MARK: F-8 逃げ道フレーズ（常時表示）

    private var escapePhrasesPane: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Label("逃げ道フレーズ", systemImage: "lifepreserver")
                    .font(.headline)
                Button {
                    showPhraseHelp = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showPhraseHelp, arrowEdge: .bottom) {
                    Text("答えられない質問に無理に答えると、事実でない内容を口走るリスクがあります。「持ち帰って確認します」と宣言するのも正しい回答です。詰まったらここのフレーズをそのまま使ってください。")
                        .font(Theme.Fonts.caption)
                        .padding(Theme.Spacing.lg)
                        .frame(width: 300)
                }
                .accessibilityLabel("逃げ道フレーズの説明")
                Spacer()
                Button {
                    showPhraseEditor = true
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("フレーズを編集")
                .accessibilityLabel("フレーズを編集")
            }
            Text("答えに詰まったらこのまま使ってください")
                .font(Theme.Fonts.captionSmall)
                .foregroundStyle(.secondary)

            ForEach(meeting.phraseStore.phrases, id: \.self) { phrase in
                HStack(alignment: .top, spacing: 6) {
                    Text("「\(phrase)」")
                        .font(Theme.Fonts.caption)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    CopyButton(text: phrase, compact: true)
                        .controlSize(.small)
                }
                .panelCard(padding: Theme.Spacing.sm)
            }
            Spacer()
        }
        .padding(Theme.Spacing.md)
        .sheet(isPresented: $showPhraseEditor) {
            PhraseEditorView(phraseStore: meeting.phraseStore)
        }
    }
}

// MARK: - 逃げ道フレーズ編集シート

struct PhraseEditorView: View {
    @ObservedObject var phraseStore: PhraseStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    private var draftPhrases: [String] {
        draft.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("逃げ道フレーズの編集")
                .font(.headline)
            Text("1行に1フレーズ書いてください。空行と重複は保存時に取り除かれます。")
                .font(Theme.Fonts.captionSmall)
                .foregroundStyle(.secondary)

            TextEditor(text: $draft)
                .font(Theme.Fonts.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.Colors.inputBG)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).stroke(Theme.Colors.border))

            HStack {
                Button("デフォルトに戻す") {
                    draft = EscapePhrases.all.joined(separator: "\n")
                }
                .buttonStyle(.bordered)
                .disabled(draftPhrases == EscapePhrases.all)

                Spacer()

                Button("キャンセル") { dismiss() }
                    .buttonStyle(.bordered)

                Button("保存") {
                    phraseStore.save(draftPhrases)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draftPhrases.isEmpty)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 480, height: 320)
        .onAppear { draft = phraseStore.phrases.joined(separator: "\n") }
    }
}
