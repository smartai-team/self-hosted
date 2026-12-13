import SwiftUI

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        switch cleaned.count {
        case 6:
            r = Double((value >> 16) & 0xff) / 255
            g = Double((value >> 8) & 0xff) / 255
            b = Double(value & 0xff) / 255
            a = 1
        case 8:
            r = Double((value >> 24) & 0xff) / 255
            g = Double((value >> 16) & 0xff) / 255
            b = Double((value >> 8) & 0xff) / 255
            a = Double(value & 0xff) / 255
        default:
            r = 0.47
            g = 0.5
            b = 0.71
            a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

enum SATProjectColors {
    static let defaultHex = "#64748b"

    static func normalizedHex(_ input: String?) -> String {
        let c = String(input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return c.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil ? c : defaultHex
    }
}
