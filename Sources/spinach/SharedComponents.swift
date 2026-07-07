import SwiftUI
import AppKit

// MARK: - 共有UI部品

/// エラー表示用の「メッセージ + 対処ヒント」ペア
struct DisplayError {
    let message: String
    let hint: String?

    init(_ error: Error) {
        message = error.localizedDescription
        hint = (error as? OllamaClient.OllamaError)?.recoveryHint
    }
}

/// モデル選択 Picker。取得中スピナーと取得失敗時の再取得ボタンを内蔵する
struct ModelPicker: View {
    @Binding var selection: String
    let models: [String]
    var isLoading = false
    var onRetry: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .help("モデル一覧を取得中…")
                Text("モデル取得中")
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(.secondary)
            } else if models.isEmpty, let onRetry {
                Text("モデル未取得")
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(.secondary)
                Button {
                    onRetry()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("モデル一覧を取得できませんでした。Ollama の起動と接続設定を確認して再取得してください。")
                .accessibilityLabel("モデル一覧を再取得")
            } else {
                Picker("モデル", selection: $selection) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
                .accessibilityLabel("Ollamaモデル")
            }
        }
    }
}

/// NSPasteboard コピー + 「コピーしました」表示を持つ再利用ボタン
struct CopyButton: View {
    let text: String
    var label = "コピー"
    var compact = false
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            if compact {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            } else {
                Label(copied ? "コピーしました" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        }
        .disabled(text.isEmpty)
        .accessibilityLabel(copied ? "コピーしました" : label)
    }
}

/// プレースホルダー付き TextEditor
struct PlaceholderTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var fontSize: CGFloat = 13

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: fontSize))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Theme.Colors.inputBG)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.medium).stroke(Theme.Colors.border))
            if text.isEmpty {
                Text(placeholder)
                    .foregroundStyle(.secondary)
                    .font(.system(size: fontSize))
                    .padding(.top, 14)
                    .padding(.leading, 12)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// アイコン + メッセージ + 対処ヒントを持つエラー表示
struct ErrorBanner: View {
    let message: String
    var hint: String?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(Theme.Colors.danger)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(message)
                    .font(Theme.Fonts.body)
                    .foregroundStyle(Theme.Colors.danger)
                    .textSelection(.enabled)
                if let hint {
                    Text(hint)
                        .font(Theme.Fonts.captionSmall)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .panelCard(background: Theme.Colors.dangerBG)
    }
}

/// アイコン + タイトル + 説明（+ 任意のアクション）を持つ空状態表示
struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String?
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(Theme.Fonts.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(Theme.Fonts.captionSmall)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            if let actionLabel, let action {
                Button(actionLabel, action: action)
                    .buttonStyle(.bordered)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 40)
    }
}
