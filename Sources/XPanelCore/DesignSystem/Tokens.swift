import Foundation
import SwiftUI

enum Space {
    static let page: CGFloat = 32
    static let gap: CGFloat = 16
    static let card: CGFloat = 22
    static let radius: CGFloat = 16
}

enum Tone {
    static let success = Color(hex: 0x3FCB7E)
    static let warning = Color(hex: 0xF2A93B)
    static let danger = Color(hex: 0xEF5B5B)
}

enum Typo {
    static let title = Font.system(size: 26, weight: .bold, design: .rounded)
    static let heading = Font.system(size: 16, weight: .bold, design: .rounded)
    static let body = Font.system(size: 13.5)
    static let label = Font.system(size: 13, weight: .medium)
    static let caption = Font.system(size: 11.5)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let monoSmall = Font.system(size: 11.5, design: .monospaced)
    static let stateTitle = Font.system(size: 22, weight: .bold, design: .rounded)
    static let navIcon = Font.system(size: 12.5, weight: .medium)
    static func navItem(selected: Bool) -> Font { .system(size: 13, weight: selected ? .semibold : .regular) }

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

enum Radius {
    static let control: CGFloat = 9
    static let card: CGFloat = Space.radius
    static let inner: CGFloat = 12
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha)
    }
}
