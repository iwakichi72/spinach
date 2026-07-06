import SwiftUI

/// デザイントークン。色・フォント・余白・角丸をここに集約する。
/// 色はすべてシステム色ベース（ダークモード自動対応）。
enum Theme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
    }

    enum Radius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 10
    }

    enum Fonts {
        static let body = Font.system(size: 13)
        static let bodyLarge = Font.system(size: 14)
        static let caption = Font.system(size: 12)
        static let captionSmall = Font.system(size: 11)
        static let tiny = Font.system(size: 10)
        static let badge = Font.system(size: 10, weight: .semibold)
        static let smallBadge = Font.system(size: 11, weight: .semibold)
        static let mono = Font.system(size: 11, design: .monospaced)
        static let monoEditor = Font.system(size: 12, design: .monospaced)
        static let sectionTitle = Font.subheadline.bold()
        static let fieldLabel = Font.caption.bold()
        static let quadrantTitle = Font.system(size: 12, weight: .bold)
    }

    enum Colors {
        static let panelBG = Color.secondary.opacity(0.08)
        static let answerBG = Color.secondary.opacity(0.12)
        static let accentBG = Color.accentColor.opacity(0.10)
        static let badgeBG = Color.accentColor.opacity(0.15)
        static let danger = Color.red
        static let dangerBG = Color.red.opacity(0.08)
        static let warning = Color.orange
        static let warningBG = Color.orange.opacity(0.08)
        static let successBG = Color.green.opacity(0.10)
        static let inputBG = Color(nsColor: .textBackgroundColor)
        static let border = Color.secondary.opacity(0.3)
    }
}

/// 「padding + パネル背景 + 角丸」の頻出パターン
struct PanelCard: ViewModifier {
    var background: Color = Theme.Colors.panelBG
    var padding: CGFloat = 10
    var radius: CGFloat = Theme.Radius.medium

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

extension View {
    func panelCard(background: Color = Theme.Colors.panelBG,
                   padding: CGFloat = 10,
                   radius: CGFloat = Theme.Radius.medium) -> some View {
        modifier(PanelCard(background: background, padding: padding, radius: radius))
    }
}
