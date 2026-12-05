import Foundation
import SwiftUI

/// Дорожки на шкале времени, как у сейсмографа: у каждой строки свои метки-события.
/// Метка стоит там, где событие было, и длится столько же; наведение — подсказка, щелчок — выбор.
struct TimelineLanes: View {
    @Environment(ThemeStore.self) var theme
    struct Mark: Equatable {
        /// Доли шкалы 0...1
        let start: Double
        let end: Double
        let id: String
        /// Свой цвет метки; nil — цвет дорожки
        var color: Color? = nil
    }
    struct Lane: Equatable, Identifiable {
        let id: String
        let title: String
        let value: String
        let color: Color
        let marks: [Mark]
    }
    let lanes: [Lane]
    let ticks: [String]
    var labelWidth: CGFloat = 170
    var tooltip: (String) -> String? = { _ in nil }
    var onSelect: (String) -> Void = { _ in }
    var selected: String?
    @State private var hover: (lane: String, mark: Mark)?
    /// Радиус захвата метки курсором и щелчком, в точках
    private let reach: CGFloat = 24
    @State private var width: CGFloat = 1

    var body: some View {
        let t = theme.current
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lanes) { lane in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lane.title).font(Typo.label).foregroundStyle(t.ink).lineLimit(1)
                        Text(lane.value).font(Typo.caption).foregroundStyle(t.muted).lineLimit(1)
                    }
                    .frame(width: labelWidth, alignment: .leading)
                    track(lane)
                }
            }
            HStack(spacing: 14) {
                Color.clear.frame(width: labelWidth, height: 1)
                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.offset) { i, s in
                        Text(s).font(Typo.caption).foregroundStyle(t.muted).monospacedDigit().lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : (i == ticks.count - 1 ? .trailing : .center))
                    }
                }
            }
        }
    }

    /// Выбранная метка (под курсором или открытая) — во всю высоту, с обводкой и направляющей, остальные приглушены:
    /// видно, какую именно откроет щелчок
    private func track(_ lane: Lane) -> some View {
        let t = theme.current
        let hovered = hover?.lane == lane.id ? hover?.mark.id : nil
        return Canvas { gc, size in
            gc.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8), with: .color(t.ink.opacity(0.04)))
            for i in 1..<max(2, ticks.count) - 1 {
                let x = size.width * CGFloat(i) / CGFloat(max(1, ticks.count - 1))
                gc.fill(Path(CGRect(x: x, y: 6, width: 1, height: size.height - 12)), with: .color(t.line))
            }
            let active = hovered ?? (lane.marks.contains { $0.id == selected } ? selected : nil)
            if let h = active.flatMap({ id in lane.marks.first { $0.id == id } }) {
                let cx = size.width * (h.start + h.end) / 2
                gc.fill(Path(CGRect(x: cx - 1, y: 0, width: 2, height: size.height)), with: .color(t.ink.opacity(0.5)))
            }
            for m in lane.marks {
                let x0 = size.width * m.start, w = max(8, size.width * (m.end - m.start))
                let x = min(size.width - w, x0)
                let on = m.id == active
                let rect = CGRect(x: x, y: on ? 3 : 8, width: w, height: size.height - (on ? 6 : 16))
                let color = (m.color ?? lane.color).opacity(active == nil || on ? 1 : 0.35)
                let path = Path(roundedRect: rect, cornerRadius: min(4, w / 2))
                gc.fill(path, with: .color(color))
                if on { gc.stroke(path, with: .color(t.ink), lineWidth: 1.5) }
            }
        }
        .frame(height: 36)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = max(1, $0)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): hover = nearest(lane, p.x).map { (lane.id, $0) }
            case .ended: if hover?.lane == lane.id { hover = nil }
            }
        }
        .gesture(SpatialTapGesture().onEnded { v in if let m = nearest(lane, v.location.x) { onSelect(m.id) } })
        .pointerStyle(hovered != nil ? .link : nil)
        .overlay(alignment: .topLeading) {
            if let h = hover, h.lane == lane.id, let base = tooltip(h.mark.id) {
                let others = neighbours(lane, h.mark)
                let text = others > 0 ? base + "\n" + L("ds.timeline.more \(others)") : base
                Text(text).font(Typo.caption).foregroundStyle(t.ink)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(t.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(t.line))
                    .fixedSize()
                    .alignmentGuide(.leading) { d in min(0, max(d.width - width, d.width / 2 - width * (h.mark.start + h.mark.end) / 2)) }
                    .offset(y: -30)
                    .allowsHitTesting(false)
            }
        }
        .zIndex(hover?.lane == lane.id ? 1 : 0)
    }

    /// Ближайшая метка в пределах reach от курсора: метки тонкие, точно в них не попасть.
    /// Расстояние — до края метки, внутри метки оно нулевое
    private func nearest(_ lane: Lane, _ x: CGFloat) -> Mark? {
        let f = Double(x / width), slack = Double(reach / width)
        func distance(_ m: Mark) -> Double { f < m.start ? m.start - f : (f > m.end ? f - m.end : 0) }
        return lane.marks.filter { distance($0) <= slack }.min { distance($0) < distance($1) }
    }

    /// Сколько ещё меток рядом с выбранной: на месяце визиты сливаются, подсказка говорит, что их там несколько
    private func neighbours(_ lane: Lane, _ m: Mark) -> Int {
        let slack = Double(reach / width)
        return lane.marks.filter { $0.id != m.id && $0.end >= m.start - slack && $0.start <= m.end + slack }.count
    }
}
