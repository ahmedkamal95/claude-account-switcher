import SwiftUI
import SwitcherCore

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        func ns(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { ns($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) })
    }
    static let brand = Color(light: 0x5A4FCF, dark: 0x9C94F5)
    static let brandFill = Color(light: 0x5A4FCF, dark: 0x6A60DA)
    static let canvas = Color(light: 0xF7F6FB, dark: 0x16151B)
    static let side = Color(light: 0xEEECF6, dark: 0x1C1B23)
    static let card = Color(light: 0xFFFFFF, dark: 0x22212A)
    static let field = Color(light: 0xF1F0F6, dark: 0x2D2B37)
    static let line = Color.primary.opacity(0.09)
    static let good = Color(light: 0x1B7A4B, dark: 0x5CCB95)
    static let bad = Color(light: 0xB3261E, dark: 0xFF8A80)
}

extension AccountColor {
    var solid: Color {
        switch self {
        case .purple: Color(hex: 0x7F77DD)
        case .teal: Color(hex: 0x1D9E75)
        case .coral: Color(hex: 0xD85A30)
        case .blue: Color(hex: 0x378ADD)
        case .pink: Color(hex: 0xD4537E)
        case .amber: Color(hex: 0xBA7517)
        }
    }
    var soft: Color {
        switch self {
        case .purple: Color(hex: 0xCECBF6)
        case .teal: Color(hex: 0x9FE1CB)
        case .coral: Color(hex: 0xF5C4B3)
        case .blue: Color(hex: 0xB5D4F4)
        case .pink: Color(hex: 0xF4C0D1)
        case .amber: Color(hex: 0xFAC775)
        }
    }
    var ink: Color {
        switch self {
        case .purple: Color(hex: 0x26215C)
        case .teal: Color(hex: 0x04342C)
        case .coral: Color(hex: 0x4A1B0C)
        case .blue: Color(hex: 0x042C53)
        case .pink: Color(hex: 0x4B1528)
        case .amber: Color(hex: 0x412402)
        }
    }
    var title: String { rawValue.capitalized }
}

extension Color {
    /// Orange that stays readable as text on both light and dark backgrounds.
    static let warningText = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemOrange : NSColor(srgbRed: 0.60, green: 0.30, blue: 0, alpha: 1)
    })
}

struct Avatar: View {
    let account: Account
    var size: CGFloat = 36
    var mono = false
    var body: some View {
        Text(account.initial)
            .font(.system(size: size * (size < 24 ? 0.6 : 0.42), weight: .semibold))
            .foregroundStyle(mono ? Color.primary : account.color.ink)
            .frame(width: size, height: size)
            .background(Circle().fill(mono ? Color.primary.opacity(0.15) : account.color.soft))
            .accessibilityHidden(true)
    }
}

struct Ring: View {
    let fraction: Double
    let color: Color
    var width: CGFloat = 5
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: width)
            Circle().trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
    }
}
