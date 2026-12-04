import Foundation
import SwiftUI

struct DSScroll<Content: View>: View {
    @EnvironmentObject var theme: ThemeStore
    /// Не выше содержимого: короткая таблица не растягивает карточку до низа окна
    var fitsContent = false
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat?
    @StateObject private var pos = DSScrollPosition()
    /// Не наблюдаем: смещение меняется каждый кадр прокрутки, перерисовываться должен только ползунок
    @StateObject private var holder = DSScrollHolder()

    var body: some View {
        let s = holder.s
        ScrollView(.vertical) { content }
            .scrollIndicators(.never)
            .scrollPosition($pos.position)
            .onScrollGeometryChange(for: DSScrollMetrics.self) { g in
                DSScrollMetrics(
                    offset: g.contentOffset.y + g.contentInsets.top,
                    content: g.contentSize.height,
                    visible: g.containerSize.height)
            } action: { _, m in
                if m != s.m { s.m = m; s.flash() }
            }
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentSize.height
            } action: { _, h in
                if fitsContent, h != contentHeight { contentHeight = h }
            }
            .frame(maxHeight: fitsContent ? (contentHeight ?? .infinity) : .infinity)
            .overlay(alignment: .topTrailing) { DSScrollThumb(s: s, pos: pos) }
            .onHover {
                s.hoverArea = $0; if $0 { s.flash() }
            }
    }
}

@MainActor
final class DSScrollPosition: ObservableObject {
    @Published var position = ScrollPosition(edge: .top)
}

@MainActor
final class DSScrollHolder: ObservableObject {
    let s = DSScrollState()
}

struct DSScrollThumb: View {
    @EnvironmentObject var theme: ThemeStore
    @ObservedObject var s: DSScrollState
    let pos: DSScrollPosition

    var body: some View {
        let m = s.m
        if m.content > m.visible + 1, m.visible > 40 {
            let track = m.visible - 8
            let h = max(32, track * m.visible / m.content)
            let range = max(1, m.content - m.visible)
            let p = min(1, max(0, m.offset / range))
            let y = 4 + (track - h) * p
            let wide = s.hoverThumb || s.dragging
            ZStack(alignment: .trailing) {
                Color.clear.frame(width: 14, height: h).contentShape(Rectangle())
                Capsule()
                    .fill(theme.current.ink.opacity(wide ? 0.45 : 0.28))
                    .frame(width: wide ? 8 : 5, height: h)
            }
            .padding(.trailing, 3)
            .offset(y: y)
            .opacity(s.visible || s.dragging || s.hoverThumb || DSScrollState.alwaysShowThumb ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: wide)
            .animation(.easeOut(duration: 0.25), value: s.visible)
            .onHover { s.hoverThumb = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !s.dragging { s.dragging = true; s.dragStart = m.offset }
                        let ratio = range / max(1, track - h)
                        let target = min(range, max(0, s.dragStart + g.translation.height * ratio))
                        pos.position.scrollTo(y: target)
                    }
                    .onEnded { _ in
                        s.dragging = false; s.flash()
                    }
            )
        }
    }
}

struct DSScrollMetrics: Equatable {
    var offset: CGFloat = 0
    var content: CGFloat = 0
    var visible: CGFloat = 0
}

@MainActor
final class DSScrollState: ObservableObject {
    nonisolated(unsafe) static var alwaysShowThumb = false
    @Published var m = DSScrollMetrics()
    @Published var visible = false
    @Published var hoverThumb = false
    @Published var dragging = false
    var hoverArea = false
    var dragStart: CGFloat = 0
    private var hideWork: DispatchWorkItem?

    func flash() {
        if !visible { visible = true }
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.dragging, !self.hoverThumb else { return }
            self.visible = false
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: w)
    }
}
