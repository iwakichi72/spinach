import SwiftUI
import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var tab: AppTab = .progress {
        didSet {
            if let reportMode = tab.reportMode { mode = reportMode }
        }
    }
    @Published var mode: ReportMode = .progress
    // タブ（レポートモード）ごとに入力・結果・エラーを保持し、タブ切替で失われないようにする
    @Published var inputs: [ReportMode: String] = [:]
    @Published var results: [ReportMode: GenerationResult] = [:]
    @Published var errors: [ReportMode: DisplayError] = [:]
    @Published var isLoading = false
    @Published var isLoadingModels = false
    @Published var models: [String] = []
    @Published var selectedModel: String = ""
    @Published var showSettings = false

    // 「もっと短く」用: 現在の出力を生成したときの入力とモード
    private var generatedInput: String = ""
    private var generatedMode: ReportMode = .progress

    let history = HistoryStore()
    let promptStore = PromptStore()
    let settings = AppSettings()
    let meeting = MeetingState()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        // 履歴の更新を自身の変更として通知し、ビューを再描画させる
        history.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var currentInput: String { inputs[mode] ?? "" }
    var currentResult: GenerationResult? { results[mode] }
    var currentError: DisplayError? { errors[mode] }

    func loadModels() async {
        isLoadingModels = true
        do {
            models = try await OllamaClient.listModels()
            if selectedModel.isEmpty || !models.contains(selectedModel), let first = models.first {
                selectedModel = first
            }
        } catch is CancellationError {
        } catch {
            models = []
            errors[mode] = DisplayError(error)
        }
        isLoadingModels = false
    }

    func generate(shorten: Bool = false) {
        let targetInput = shorten ? generatedInput : currentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetMode = shorten ? generatedMode : mode
        guard !targetInput.isEmpty, !selectedModel.isEmpty, !isLoading else { return }

        isLoading = true
        errors[targetMode] = nil
        Task {
            do {
                let result = try await OllamaClient.generate(
                    model: selectedModel, mode: targetMode, input: targetInput,
                    promptTemplate: promptStore.template, shorten: shorten
                )
                self.results[targetMode] = result
                self.generatedInput = targetInput
                self.generatedMode = targetMode
                self.history.add(mode: targetMode, input: targetInput, result: result)
            } catch is CancellationError {
            } catch {
                self.errors[targetMode] = DisplayError(error)
            }
            self.isLoading = false
        }
    }

    func showHistory(_ entry: HistoryEntry) {
        results[entry.mode] = GenerationResult(report: entry.report, questions: entry.questions,
                                               suggestions: entry.suggestions ?? [])
        generatedInput = entry.input
        generatedMode = entry.mode
        // 該当モードのタブへ切り替えて結果を見せる
        tab = AppTab(reportMode: entry.mode)
    }
}

struct ContentView: View {
    @StateObject private var state = AppState()
    @State private var confirmingClearHistory = false
    @State private var isHistoryVisible = true
    @State private var isTemplateExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                Picker("モード", selection: $state.tab) {
                    ForEach(AppTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button {
                    isHistoryVisible.toggle()
                } label: {
                    Image(systemName: isHistoryVisible ? "sidebar.right" : "sidebar.squares.right")
                }
                .help(isHistoryVisible ? "履歴を隠す" : "履歴を表示")
                .accessibilityLabel(isHistoryVisible ? "履歴を隠す" : "履歴を表示")
                .disabled(state.tab.reportMode == nil)

                Button {
                    state.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("設定（プロンプト / Ollama 接続先）")
                .accessibilityLabel("設定")
            }
            .padding([.horizontal, .top], Theme.Spacing.md)

            switch state.tab {
            case .meetingPrep:
                MeetingPrepView(meeting: state.meeting,
                                models: state.models, selectedModel: $state.selectedModel,
                                isLoadingModels: state.isLoadingModels,
                                onRetryModels: { Task { await state.loadModels() } })
            case .practice:
                PracticeView(meeting: state.meeting,
                             models: state.models, selectedModel: $state.selectedModel,
                             isLoadingModels: state.isLoadingModels,
                             onRetryModels: { Task { await state.loadModels() } },
                             onOpenPrepTab: { state.tab = .meetingPrep })
            default:
                reportLayout
            }
        }
        .task { await state.loadModels() }
        .sheet(isPresented: $state.showSettings) {
            SettingsSheet(promptStore: state.promptStore, settings: state.settings,
                          onConnectionSaved: { Task { await state.loadModels() } })
        }
    }

    private var reportLayout: some View {
        HSplitView {
            inputPane
                .frame(minWidth: 360, idealWidth: 420)
            HSplitView {
                outputPane
                    .frame(minWidth: 320)
                if isHistoryVisible {
                    historyPane
                        .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
                }
            }
        }
    }

    // MARK: - 左: 入力

    private var inputBinding: Binding<String> {
        Binding(get: { state.inputs[state.mode] ?? "" },
                set: { state.inputs[state.mode] = $0 })
    }

    private var generationActionStatus: GenerationActionStatus {
        GenerationActionStatus(input: state.currentInput, selectedModel: state.selectedModel, isLoading: state.isLoading)
    }

    private var inputPane: some View {
        let actionStatus = generationActionStatus
        return VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            templatePreview

            PlaceholderTextEditor(text: inputBinding,
                                  placeholder: "思いつくままに書いてください。整理しなくていいです",
                                  fontSize: 14)
                .accessibilityLabel("整形前のメモ")

            HStack {
                Button {
                    state.generate()
                } label: {
                    if state.isLoading {
                        HStack(spacing: Theme.Spacing.xs) {
                            ProgressView().controlSize(.small)
                            Text("整形中…")
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label("整形する", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!actionStatus.canGenerate)
                .help(actionStatus.message ?? "入力を整形します")
                .keyboardShortcut(.return, modifiers: .command)

                ModelPicker(selection: $state.selectedModel, models: state.models,
                            isLoading: state.isLoadingModels,
                            onRetry: { Task { await state.loadModels() } })
            }

            if let message = actionStatus.message {
                Label(message, systemImage: actionStatus.canGenerate ? "checkmark.circle" : "info.circle")
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Spacing.md)
    }

    private var templatePreview: some View {
        let hasInput = !state.currentInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Label("出力の型", systemImage: "text.badge.checkmark")
                    .font(Theme.Fonts.fieldLabel)
                    .foregroundStyle(.secondary)
                Spacer()
                if hasInput {
                    Button {
                        withAnimation { isTemplateExpanded.toggle() }
                    } label: {
                        Image(systemName: isTemplateExpanded ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(isTemplateExpanded ? "出力の型を折りたたむ" : "出力の型を表示")
                    .accessibilityLabel(isTemplateExpanded ? "出力の型を折りたたむ" : "出力の型を表示")
                }
            }

            if !hasInput || isTemplateExpanded {
                Text(state.mode.template)
                    .font(Theme.Fonts.mono)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !hasInput {
                    Text(state.mode.messyInputExample)
                        .font(Theme.Fonts.captionSmall)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text(state.mode.templateSummary)
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .panelCard(padding: Theme.Spacing.sm)
    }

    // MARK: - 中央: 出力

    private var outputPane: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack {
                Text("出力")
                    .font(.headline)
                Spacer()
                Button {
                    state.generate(shorten: true)
                } label: {
                    Label("もっと短く", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(.bordered)
                .disabled(state.currentResult == nil || state.isLoading)

                CopyButton(text: state.currentResult?.report ?? "")
                    .buttonStyle(.bordered)
            }

            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                        if let result = state.currentResult {
                            Text(result.report)
                                .font(Theme.Fonts.bodyLarge)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if !result.questions.isEmpty {
                                itemsBox(title: "上司に聞かれそうな質問", items: result.questions,
                                         icon: "questionmark.bubble", tint: .secondary)
                            }

                            if !result.suggestions.isEmpty {
                                itemsBox(title: "補足すると良さそうな情報", items: result.suggestions,
                                         icon: "lightbulb", tint: .orange)
                            }
                        } else if !state.isLoading && state.currentError == nil {
                            EmptyStateView(icon: "wand.and.stars",
                                           title: "左に思いつくまま書いて「整形する」",
                                           message: "整理は不要です。乱雑なメモから上司に送れる報告文を作ります")
                        }

                        if let error = state.currentError {
                            ErrorBanner(message: error.message, hint: error.hint)
                        }
                    }
                    .padding(Theme.Spacing.xs)
                }

                if state.isLoading {
                    VStack(spacing: Theme.Spacing.sm) {
                        ProgressView()
                        Text("整形中…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background.opacity(0.7))
                }
            }
        }
        .padding(Theme.Spacing.md)
    }

    private func itemsBox(title: String, items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(Theme.Fonts.sectionTitle)
                .foregroundStyle(tint == .secondary ? Color.secondary : tint)
            ForEach(items, id: \.self) { item in
                Text("・\(item)")
                    .font(Theme.Fonts.body)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .panelCard(background: tint.opacity(0.08))
    }

    // MARK: - 右: 履歴

    private var historyPane: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("履歴（直近\(HistoryStore.maxEntries)件）")
                    .font(.headline)
                Spacer()
                Button {
                    confirmingClearHistory = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(state.history.entries.isEmpty)
                .help("履歴をすべて削除")
                .accessibilityLabel("履歴をすべて削除")
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.md)
            .confirmationDialog("履歴をすべて削除しますか？", isPresented: $confirmingClearHistory) {
                Button("すべて削除", role: .destructive) { state.history.clear() }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("この操作は取り消せません。")
            }

            if state.history.entries.isEmpty {
                EmptyStateView(icon: "clock",
                               title: "まだありません",
                               message: "整形すると自動でここに残ります")
                    .padding(.horizontal, Theme.Spacing.md)
                Spacer()
            } else {
                List(state.history.entries) { entry in
                    Button {
                        state.showHistory(entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.mode.rawValue)
                                    .font(Theme.Fonts.smallBadge)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.Colors.badgeBG)
                                    .clipShape(Capsule())
                                Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    .font(Theme.Fonts.tiny)
                                    .foregroundStyle(.secondary)
                            }
                            Text(entry.report)
                                .font(Theme.Fonts.captionSmall)
                                .lineLimit(2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.sidebar)
            }
        }
    }
}

// MARK: - 設定シート（プロンプト / 接続）

struct SettingsSheet: View {
    @ObservedObject var promptStore: PromptStore
    @ObservedObject var settings: AppSettings
    var onConnectionSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Page: String, CaseIterable, Identifiable {
        case prompt = "プロンプト"
        case connection = "接続"
        var id: String { rawValue }
    }
    @State private var page: Page = .prompt

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack {
                Text("設定")
                    .font(.headline)
                Picker("ページ", selection: $page) {
                    ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                Spacer()
                Button("閉じる") { dismiss() }
            }

            // switch で切り替えるとページ移動のたびに @State（未保存の編集）が破棄されるため、
            // 両ページを保持して表示だけ切り替える
            ZStack {
                PromptSettingsView(promptStore: promptStore)
                    .opacity(page == .prompt ? 1 : 0)
                    .allowsHitTesting(page == .prompt)
                ConnectionSettingsView(settings: settings, onSaved: onConnectionSaved)
                    .opacity(page == .connection ? 1 : 0)
                    .allowsHitTesting(page == .connection)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(width: 680, height: 560)
    }
}

// MARK: - プロンプト設定ページ

struct PromptSettingsView: View {
    @ObservedObject var promptStore: PromptStore
    @State private var draft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LLMに渡すシステムプロンプトです。以下のプレースホルダーが生成時に置換されます:\n{{MODE}} = モード名 / {{TEMPLATE}} = モードのテンプレート / {{MODE_NOTE}} = モード固有の注意 / {{Q_SEP}} {{S_SEP}} = 質問・補足セクションの区切り行")
                .font(Theme.Fonts.captionSmall)
                .foregroundStyle(.secondary)

            TextEditor(text: $draft)
                .font(Theme.Fonts.monoEditor)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.Colors.inputBG)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).stroke(Theme.Colors.border))

            HStack {
                Button("デフォルトに戻す") {
                    draft = Prompt.defaultTemplate
                }
                .buttonStyle(.bordered)
                .disabled(draft == Prompt.defaultTemplate)

                if draft != promptStore.template {
                    Text("未保存の変更があります")
                        .font(Theme.Fonts.captionSmall)
                        .foregroundStyle(Theme.Colors.warning)
                }

                Spacer()

                Button("保存") {
                    promptStore.template = draft
                    promptStore.save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft == promptStore.template)
            }
        }
        .onAppear { draft = promptStore.template }
    }
}

// MARK: - 接続設定ページ

struct ConnectionSettingsView: View {
    @ObservedObject var settings: AppSettings
    var onSaved: () -> Void

    @State private var hostDraft = ""
    @State private var portDraft = ""
    @State private var isTesting = false
    @State private var testMessage: String?
    @State private var testSucceeded = false

    private var draftURL: URL? {
        let host = hostDraft.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, let port = Int(portDraft), (1...65535).contains(port) else { return nil }
        return URL(string: "http://\(host):\(port)")
    }

    private var isDirty: Bool {
        hostDraft != settings.host || portDraft != String(settings.port)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Ollama サーバーの接続先です。通常は変更不要です（デフォルト: localhost:11434）。")
                .font(Theme.Fonts.captionSmall)
                .foregroundStyle(.secondary)

            HStack(spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("ホスト")
                        .font(Theme.Fonts.fieldLabel)
                        .foregroundStyle(.secondary)
                    TextField("localhost", text: $hostDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("ポート")
                        .font(Theme.Fonts.fieldLabel)
                        .foregroundStyle(.secondary)
                    TextField("11434", text: $portDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }
            }

            HStack(spacing: Theme.Spacing.sm) {
                Button {
                    testConnection()
                } label: {
                    if isTesting {
                        HStack(spacing: Theme.Spacing.xs) {
                            ProgressView().controlSize(.small)
                            Text("接続テスト中…")
                        }
                    } else {
                        Label("接続テスト", systemImage: "bolt.horizontal")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(draftURL == nil || isTesting)

                if let testMessage {
                    Label(testMessage, systemImage: testSucceeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(testSucceeded ? Color.green : Theme.Colors.danger)
                }
            }

            if draftURL == nil {
                Text("ホストとポート（1〜65535）を正しく入力してください。")
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(Theme.Colors.warning)
            }

            Spacer()

            HStack {
                Button("デフォルトに戻す") {
                    settings.resetToDefault()
                    loadDrafts()
                    onSaved()
                }
                .buttonStyle(.bordered)
                .disabled(!settings.isCustomized && !isDirty)

                if isDirty {
                    Text("未保存の変更があります")
                        .font(Theme.Fonts.captionSmall)
                        .foregroundStyle(Theme.Colors.warning)
                }

                Spacer()

                Button("保存") {
                    guard let port = Int(portDraft) else { return }
                    settings.host = hostDraft
                    settings.port = port
                    settings.save()
                    loadDrafts()
                    onSaved()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draftURL == nil || !isDirty)
            }
        }
        .onAppear { loadDrafts() }
    }

    private func loadDrafts() {
        hostDraft = settings.host
        portDraft = String(settings.port)
    }

    private func testConnection() {
        guard let url = draftURL else { return }
        isTesting = true
        testMessage = nil
        Task {
            do {
                let models = try await OllamaClient.listModels(baseURL: url)
                testSucceeded = true
                testMessage = "接続成功（モデル \(models.count) 件）"
            } catch {
                testSucceeded = false
                testMessage = error.localizedDescription
            }
            isTesting = false
        }
    }
}
