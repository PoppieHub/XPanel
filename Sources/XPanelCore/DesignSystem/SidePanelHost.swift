import Foundation
import SwiftUI

/// Вместо системного .inspector: тот добавлял тулбар окна (сдвигал раскладку) и падал при закрытии.
/// Основная часть — с minWidth 0 и обрезкой: широкое содержимое страницы не выталкивает панель за край окна.
struct SidePanelHost<Item, Main: View, Panel: View>: View {
    @Environment(ThemeStore.self) var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: Item?
    /// Одна ширина для всех панелей: в узкой QR-код, подсказки и ссылки сжимаются
    var width: CGFloat = 460
    var onClose: () -> Void
    @ViewBuilder var main: Main
    @ViewBuilder var panel: (Item) -> Panel

    var body: some View {
        GeometryReader { g in
            let preferredWidth = item == nil ? 0 : width
            let overlay = g.size.width < preferredWidth + 520
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    main.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity).clipped()
                    Color.clear.frame(width: overlay ? 0 : preferredWidth)
                }
                .zIndex(0)
                if item != nil && overlay {
                    Color.black.opacity(0.18).ignoresSafeArea()
                        .backdropDismiss(onClose)
                        .transition(.opacity)
                        .zIndex(1)
                }
                if let item {
                    let width = max(0, min(preferredWidth, g.size.width - 40))
                    panel(item)
                        .frame(width: width, height: g.size.height)
                        .background(theme.current.surface.ignoresSafeArea())
                        .overlay(alignment: .leading) { Rectangle().fill(theme.current.line).frame(width: 1).ignoresSafeArea() }
                        .shadow(color: .black.opacity(overlay ? 0.18 : 0), radius: 20, x: -6)
                        .transition(.move(edge: .trailing))
                        .zIndex(2)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: item != nil)
        }
    }
}

struct SidePanelHeader: View {
    @Environment(ThemeStore.self) var theme
    let title: String
    var subtitle: String? = nil
    /// Esc закрывает панель, если внизу нет своей кнопки «Отмена»
    var escapeCloses = false
    var onClose: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.heading).foregroundStyle(theme.current.ink).lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(Typo.caption).foregroundStyle(theme.current.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            IconButton(systemName: "xmark", help: L("common.close"), action: onClose)
                .keyboardShortcut(escapeCloses ? .cancelAction : nil)
        }
        .padding(.horizontal, Space.card).padding(.top, 18).padding(.bottom, 8)
    }
}

struct SidePanelFooter<Content: View>: View {
    @Environment(ThemeStore.self) private var theme
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .padding(Space.card)
            .overlay(alignment: .top) { Rectangle().fill(theme.current.line).frame(height: 1) }
    }
}
