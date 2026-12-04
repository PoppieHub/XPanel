import Foundation
import SwiftUI

@MainActor
final class StepSliderModel: ObservableObject {
    @Published var text = ""
    @Published var dragging = false
}

/// Шкала с точками-остановками и полем ввода рядом. Бегунок защёлкивается на точках,
/// своё значение вводится в поле и ставит бегунок между соседними точками.
/// Значение 0 считается «без ограничения» и обычно стоит последней точкой.
struct StepSlider: View {
    @EnvironmentObject var theme: ThemeStore
    @Binding var value: Double
    let stops: [(Double, String)]
    var display: (Double) -> String
    var parse: (String) -> Double?
    var fieldWidth: CGFloat = 120
    @StateObject private var m = StepSliderModel()
    @FocusState private var focused: Bool

    private func position(_ v: Double) -> Double {
        if let i = stops.firstIndex(where: { $0.0 == v }) { return Double(i) }
        let finite = stops.enumerated().filter { $0.element.0 > 0 }
        guard let first = finite.first, let last = finite.last else { return 0 }
        if v <= first.element.0 { return Double(first.offset) }
        if v >= last.element.0 { return Double(last.offset) }
        for k in 0..<(finite.count - 1) {
            let a = finite[k], b = finite[k + 1]
            if v >= a.element.0, v <= b.element.0 {
                return Double(a.offset) + (v - a.element.0) / (b.element.0 - a.element.0) * Double(b.offset - a.offset)
            }
        }
        return 0
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GeometryReader { g in
                let n = max(stops.count, 2)
                let inset: CGFloat = 10
                let step = (g.size.width - inset * 2) / CGFloat(n - 1)
                let pos = position(value)
                let x = { (p: Double) -> CGFloat in inset + CGFloat(p) * step }
                ZStack(alignment: .topLeading) {
                    Capsule().fill(theme.current.line)
                        .frame(width: g.size.width - inset * 2, height: 4)
                        .offset(x: inset, y: 15)
                    Capsule().fill(theme.current.accent)
                        .frame(width: max(0, x(pos) - inset), height: 4)
                        .offset(x: inset, y: 15)
                    ForEach(stops.indices, id: \.self) { i in
                        Circle()
                            .fill(Double(i) <= pos + 0.001 ? theme.current.accent : theme.current.line)
                            .frame(width: 8, height: 8)
                            .position(x: x(Double(i)), y: 17)
                        Text(stops[i].1)
                            .font(.system(size: 10.5, weight: abs(Double(i) - pos) < 0.001 ? .semibold : .regular))
                            .foregroundStyle(abs(Double(i) - pos) < 0.001 ? theme.current.ink : theme.current.muted)
                            .fixedSize()
                            .position(x: x(Double(i)), y: 38)
                    }
                    Circle()
                        .fill(.white)
                        .overlay(Circle().stroke(theme.current.accent, lineWidth: 2))
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .frame(width: m.dragging ? 20 : 18, height: m.dragging ? 20 : 18)
                        .position(x: x(pos), y: 17)
                        .animation(m.dragging ? nil : .spring(duration: 0.25), value: pos)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { d in
                            m.dragging = true
                            let i = Int(((d.location.x - inset) / step).rounded())
                            let v = stops[min(max(i, 0), stops.count - 1)].0
                            if v != value { value = v }
                        }
                        .onEnded { _ in m.dragging = false }
                )
            }
            .frame(height: 48)
            .accessibilityElement(children: .ignore)
            .accessibilityValue(Text(verbatim: display(value)))
            .accessibilityAdjustableAction { dir in
                let i = Int(position(value).rounded()) + (dir == .increment ? 1 : -1)
                if stops.indices.contains(i) { value = stops[i].0 }
            }

            TextField("", text: $m.text)
                .inputChrome(theme.current)
                .multilineTextAlignment(.center)
                .frame(width: fieldWidth)
                .focused($focused)
                .onSubmit(commit)
        }
        .onAppear { m.text = display(value) }
        .onChange(of: value) { if !focused { m.text = display(value) } }
        .onChange(of: focused) { if !focused { commit() } }
    }

    private func commit() {
        if let v = parse(m.text) { value = v }
        m.text = display(value)
    }
}
