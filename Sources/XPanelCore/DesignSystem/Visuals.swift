import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI

@MainActor
final class Box<T>: ObservableObject {
    @Published var value: T
    init(_ v: T) { value = v }
}

struct Ring: View {
    @EnvironmentObject var theme: ThemeStore
    let title: String
    /// Доля 0...1
    let value: Double
    let caption: String
    var body: some View {
        let v = max(0, min(1, value.isFinite ? value : 0))
        let color = v > 0.9 ? Color(hex: 0xEF5B5B) : (v > 0.75 ? Color(hex: 0xF2A93B) : theme.current.accent)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).foregroundStyle(theme.current.ink).lineLimit(1)
                Spacer(minLength: 6)
                Text("\(Int((v * 100).rounded()))%")
                    .font(Typo.rounded(22, .bold)).monospacedDigit()
                    .foregroundStyle(theme.current.ink)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.current.line)
                    Capsule().fill(color).frame(width: max(6, g.size.width * v))
                        .animation(.easeOut(duration: 0.6), value: v)
                }
            }
            .frame(height: 6)
            Text(caption).font(.callout).foregroundStyle(theme.current.muted).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

@MainActor
enum QR {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ text: String) -> NSImage? {
        if let hit = cache.object(forKey: text as NSString) { return hit }
        guard let img = render(text) else { return nil }
        cache.setObject(img, forKey: text as NSString)
        return img
    }

    private static func render(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
            let cg = CIContext().createCGImage(out, from: out.extent)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: out.extent.width / 2, height: out.extent.height / 2))
    }
}

/// Один Canvas вместо Swift Charts: тот при каждом изменении размера окна заново строит всю раскладку
/// (на «Обзоре» это было ~70% времени шага).
struct LineChart: View {
    @EnvironmentObject var theme: ThemeStore
    let primary: [Double]
    let secondary: [Double]
    var label: (Double) -> String

    /// Сглаживание через середины отрезков: кривая проходит плавно и не выходит за пики
    var body: some View {
        let t = theme.current
        Canvas { gc, size in
            let top = Self.niceTop(max(primary.max() ?? 0, secondary.max() ?? 0))
            let ticks = (0...3).map { top * Double($0) / 3 }
            let labels = ticks.map { gc.resolve(Text(verbatim: label($0)).font(.system(size: 10)).foregroundStyle(t.muted)) }
            let labelW = labels.map { $0.measure(in: size).width }.max() ?? 0
            let plot = CGRect(x: 0, y: 6, width: max(1, size.width - labelW - 10), height: max(1, size.height - 12))
            func y(_ v: Double) -> CGFloat { plot.maxY - CGFloat(v / top) * plot.height }
            for (i, v) in ticks.enumerated() {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(v)))
                line.addLine(to: CGPoint(x: plot.maxX, y: y(v)))
                gc.stroke(line, with: .color(t.line), lineWidth: 1)
                gc.draw(labels[i], at: CGPoint(x: size.width, y: y(v)), anchor: .trailing)
            }
            func curve(_ values: [Double]) -> Path {
                var p = Path()
                guard values.count > 1 else { return p }
                let step = plot.width / CGFloat(values.count - 1)
                let pts = values.enumerated().map { CGPoint(x: plot.minX + CGFloat($0.offset) * step, y: y($0.element)) }
                p.move(to: pts[0])
                for i in 1..<pts.count {
                    let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
                    p.addQuadCurve(to: mid, control: pts[i - 1])
                }
                p.addLine(to: pts[pts.count - 1])
                return p
            }
            let up = curve(primary)
            if !up.isEmpty {
                var area = up
                area.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
                area.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
                area.closeSubpath()
                gc.fill(area, with: .color(t.accent.opacity(0.18)))
                gc.stroke(up, with: .color(t.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            gc.stroke(
                curve(secondary), with: .color(t.ink.opacity(0.5)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 3]))
        }
    }

    /// Верх шкалы — «круглое» число, делящееся на три шага (0, 2, 4, 6 МБ/с вместо 5,7)
    static func niceTop(_ v: Double) -> Double {
        guard v > 0 else { return 3 }
        let raw = v / 3
        let mag = pow(10, floor(log10(raw)))
        let n = raw / mag
        let nice: Double = n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10
        return nice * mag * 3
    }
}

struct TunnelRings: View {
    @EnvironmentObject var theme: ThemeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    var animated = true
    var count = 9

    private var paused: Bool { !animated || reduceMotion || activeState == .inactive }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: paused)) { ctx in
            Canvas { gc, size in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let side = min(size.width, size.height)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<count {
                    var p = (Double(i) / Double(count))
                    if animated && !reduceMotion { p = (p + t * 0.22).truncatingRemainder(dividingBy: 1) }
                    let scale = pow(p, 2.4)
                    let w = side * (0.06 + 1.1 * scale)
                    let rect = CGRect(x: center.x - w / 2, y: center.y - w / 2, width: w, height: w)
                    let path = Path(roundedRect: rect, cornerRadius: w * 0.24, style: .continuous)
                    let alpha = min(1, p * 2.2) * (1 - pow(p, 3)) * 0.9
                    gc.stroke(path, with: .color(theme.current.accent.opacity(alpha)), lineWidth: 1 + 3 * scale)
                }
                let core = CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14)
                gc.fill(Path(roundedRect: core, cornerRadius: 4), with: .color(theme.current.accent))
            }
        }
    }
}
