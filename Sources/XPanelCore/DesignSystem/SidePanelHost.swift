import Foundation
import SwiftUI

/// Вместо системного .inspector: тот добавлял тулбар окна (сдвигал раскладку) и падал при закрытии.
struct SidePanelHost<Item, Main: View, Panel: View>: View {
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: Item?
    var width: (Item) -> CGFloat
    var onClose: () -> Void
    @ViewBuilder var main: Main
    @ViewBuilder var panel: (Item) -> Panel

    var body: some View {
        GeometryReader { g in
            let preferredWidth = item.map(width) ?? 0
            let overlay = g.size.width < preferredWidth + 520
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    main.frame(maxWidth: .infinity, maxHeight: .infinity)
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
