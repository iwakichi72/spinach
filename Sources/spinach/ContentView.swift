import SwiftUI
import AppKit
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var mode: ReportMode = .progress
    @Published var input: String = ""
    @Published var result: GenerationResult?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var models: [String] = []
    @Published var selectedModel: String = ""
    @Published var copied = false
    @Published var showSettings = false

    // 「もっと短く」用: 現在の出力を生成したときの入力とモード
    private var generatedInput: String = ""
    private var generatedMode: ReportMode = .progress

    let history = HistoryStore()
    let promptStore = PromptStore()
    private var cancellables: Set<AnyCancellable> = []

    init() {
        // 履歴の更新を自身の変更として通知し、ビューを再描画させる
        history.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func loadModels() async {
        do {
            models = try await OllamaClient.listModels()
            if selectedModel.isEmpty, let first = models.first {
                selectedModel = first
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generate(shorten: Bool = false) {
        let targetInput = shorten ? generatedInput : input.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetMode = shorten ? generatedMode : mode
        guard !targetInput.isEmpty, !selectedModel.isEmpty, !isLoading else { return }

        isLoading = true
        errorMessage = nil
        Task {
            do {
                let result = try await OllamaClient.generate(
                    model: selectedModel, mode: targetMode, input: targetInput,
                    promptTemplate: promptStore.template, shorten: shorten
                )
                self.result = result
                self.generatedInput = targetInput
                self.generatedMode = targetMode
                self.history.add(mode: targetMode, input: targetInput, result: result)
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.isLoading = false
        }
    }

    func showHistory(_ entry: HistoryEntry) {
        result = GenerationResult(report: entry.report, questions: entry.questions,
                                  suggestions: entry.suggestions ?? [])
        generatedInput = entry.input
        generatedMode = entry.mode
    }

    func copyReport() {
        guard let report = result?.report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

struct ContentView: View {
    @StateObject private var state = AppState()

    var body: some View {
        HSplitView {
            inputPane
                .frame(minWidth: 360, idealWidth: 420)
            HSplitView {
                outputPane
                    .frame(minWidth: 320)
                historyPane
                    .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
            }
        }
        .task { await state.loadModels() }
    }

    // MARK: - 左: モードタブ + 入力

    private var inputPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("モード", selection: $state.mode) {
                ForEach(ReportMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            // 整形前に出力の型がわかるプレビュー
            VStack(alignment: .leading, spacing: 4) {
                Text("出力の型")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Text(state.mode.template)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            ZStack(alignment: .topLeading) {
                TextEditor(text: $state.input)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.3))
                    )
                if state.input.isEmpty {
                    Text("思いつくままに書いてください。整理しなくていいです")
                        .foregroundStyle(.secondary)
                        .padding(.top, 14)
                        .padding(.leading, 12)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                Button {
                    state.generate()
                } label: {
                    Label("整形する", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(state.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.isLoading)

                Picker("", selection: $state.selectedModel) {
                    ForEach(state.models, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)

                Button {
                    state.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("プロンプト設定")
            }
        }
        .padding(12)
        .sheet(isPresented: $state.showSettings) {
            PromptSettingsView(promptStore: state.promptStore)
        }
    }

    // MARK: - 中央: 出力

    private var outputPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("出力")
                    .font(.headline)
                Spacer()
                Button {
                    state.generate(shorten: true)
                } label: {
                    Label("もっと短く", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .disabled(state.result == nil || state.isLoading)

                Button {
                    state.copyReport()
                } label: {
                    Label(state.copied ? "コピーしました" : "コピー", systemImage: state.copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(state.result == nil)
            }

            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let result = state.result {
                            Text(result.report)
                                .font(.system(size: 14))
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
                        } else if !state.isLoading {
                            Text("左に書いて「整形する」を押してください")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 40)
                        }

                        if let error = state.errorMessage {
                            Text(error)
                                .foregroundStyle(.red)
                                .font(.system(size: 13))
                        }
                    }
                    .padding(4)
                }

                if state.isLoading {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("整形中…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background.opacity(0.7))
                }
            }
        }
        .padding(12)
    }

    private func itemsBox(title: String, items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.subheadline.bold())
                .foregroundStyle(tint == .secondary ? Color.secondary : tint)
            ForEach(items, id: \.self) { item in
                Text("・\(item)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 右: 履歴

    private var historyPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("履歴（直近\(HistoryStore.maxEntries)件）")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.top, 12)

            if state.history.entries.isEmpty {
                Text("まだありません")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                    .padding(.horizontal, 12)
                Spacer()
            } else {
                List(state.history.entries) { entry in
                    Button {
                        state.showHistory(entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.mode.rawValue)
                                    .font(.system(size: 11, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.15))
                                    .clipShape(Capsule())
                                Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Text(entry.report)
                                .font(.system(size: 11))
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

// MARK: - プロンプト設定

struct PromptSettingsView: View {
    @ObservedObject var promptStore: PromptStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("システムプロンプトの編集")
                .font(.headline)

            Text("LLMに渡すシステムプロンプトです。以下のプレースホルダーが生成時に置換されます:\n{{MODE}} = モード名 / {{TEMPLATE}} = モードのテンプレート / {{MODE_NOTE}} = モード固有の注意 / {{Q_SEP}} {{S_SEP}} = 質問・補足セクションの区切り行")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            TextEditor(text: $draft)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))

            HStack {
                Button("デフォルトに戻す") {
                    draft = Prompt.defaultTemplate
                }
                .disabled(draft == Prompt.defaultTemplate)

                if draft != promptStore.template {
                    Text("未保存の変更があります")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }

                Spacer()

                Button("キャンセル") { dismiss() }

                Button("保存") {
                    promptStore.template = draft
                    promptStore.save()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 680, height: 560)
        .onAppear { draft = promptStore.template }
    }
}
