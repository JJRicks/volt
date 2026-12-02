// Look A ("Volt"): the Android app's palette and type (Ui.java's colours, Saira), for the dashboard only. Every other
// screen is plain iOS. Colours adapt to light and dark; Saira sizes follow Dynamic Type through `relativeTo`.

import SwiftUI
import UIKit

enum DashboardLook: String, CaseIterable, Identifiable {
    case volt, ios
    var id: String { rawValue }
    var title: String { self == .volt ? L.lookVolt : L.lookIOS }
    /// The key the DEBUG switch stores the choice under (also a launch argument: -dashboardLook ios).
    static let storageKey = "dashboardLook"
}

enum VoltPalette {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    // Ui.java (Android): bg, surface, raised, text, muted, accent, accentText, ok, outline.
    static let background = dynamic(0xF3F3F0, 0x111211)
    static let surface = dynamic(0xFFFFFF, 0x1F201E)
    static let raised = dynamic(0xECECE8, 0x2A2B28)
    static let text = dynamic(0x161716, 0xF4F5F0)
    static let muted = dynamic(0x62645E, 0x9A9C95)
    static let accent = dynamic(0xD3252A, 0xE32B2F)
    static let accentText = dynamic(0xD3252A, 0xFF8A8C)
    static let ok = dynamic(0x1E8A47, 0x5FCB7E)
    static let outline = dynamic(0xDADAD5, 0x3A3B37)
    static let track = dynamic(0xE2E2DD, 0x2E2F2C)
    /// Secondary text that is no longer current (a stale range line): fainter than muted.
    static let stale = dynamic(0x9C9E98, 0x63655F)
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                  blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

enum Saira {
    enum Weight: String { case regular = "Saira-Regular", medium = "Saira-Medium", semibold = "Saira-SemiBold", bold = "Saira-Bold" }
    /// Saira at a size that scales with Dynamic Type like the given text style.
    static func font(_ weight: Weight, _ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }
}
