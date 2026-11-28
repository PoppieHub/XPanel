import Foundation
import SwiftUI

/// Вместо системного .inspector: тот добавлял тулбар окна (сдвигал раскладку) и падал при закрытии.
struct SidePanelHost<Main: View, Panel: View>: View {
    @EnvironmentObject var theme: ThemeStore
    let isOpen: Bool
    var width: CGFloat = 380
    var onClose: () -> Void
    @ViewBuilder var main: Main
    @ViewBuilder var panel: Panel

    var body: some View {
        GeometryReader { g in
            let overlay = g.size.width < width + 520
            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    main.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if isOpen && !overlay {
                        Color.clear.frame(width: width)
                    }
                }
                if isOpen && overlay {
                    Color.black.opacity(0.18).ignoresSafeArea()
                        .backdropDismiss(onClose)
                        .transition(.opacity)
                }
                if isOpen {
                    panel
                        .frame(width: min(width, g.size.width - 40))
                        .frame(maxHeight: .infinity)
                        .background(theme.current.surface.ignoresSafeArea())
                        .overlay(alignment: .leading) { Rectangle().fill(theme.current.line).frame(width: 1).ignoresSafeArea() }
                        .shadow(color: .black.opacity(overlay ? 0.18 : 0), radius: 20, x: -6)
                        .transition(.move(edge: .trailing))
                }
            }
            .animation(.spring(duration: 0.32, bounce: 0.08), value: isOpen)
        }
    }
}
