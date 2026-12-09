// Look A ("Volt"): the Android app's palette and type (Ui.java's colours, Saira), for the dashboard only. Every other
// screen is plain iOS. Colours adapt to light and dark; Saira sizes follow Dynamic Type through `relativeTo`.

import SwiftUI
import UIKit
import VoltKit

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
    static let surfaceHex: (light: UInt32, dark: UInt32) = (0xFFFFFF, 0x1F201E)
    static let surface = dynamic(surfaceHex.light, surfaceHex.dark)
    static let raised = dynamic(0xECECE8, 0x2A2B28)
    static let text = dynamic(0x161716, 0xF4F5F0)
    static let muted = dynamic(0x62645E, 0x9A9C95)
    static let accent = dynamic(0xD3252A, 0xE32B2F)
    static let accentText = dynamic(0xD3252A, 0xFF8A8C)
    /// LockThumbInk.unlockedWord (#965): the words on an unlocked lock switch, 4.5:1 or more on its pink track; the
    /// light theme's deeper red, the dark theme's accentText.
    static let unlockedWord = dynamic(LockThumbInk.unlockedWord(dark: false, accentText: 0xD3252A),
                                      LockThumbInk.unlockedWord(dark: true, accentText: 0xFF8A8C))
    static let ok = dynamic(0x1E8A47, 0x5FCB7E)
    /// Ui.danger: an error line (the connection details' stop reason).
    static let danger = dynamic(0xC21F2E, 0xFF6B6E)
    static let outline = dynamic(0xDADAD5, 0x3A3B37)
    static let track = dynamic(0xE2E2DD, 0x2E2F2C)
    /// Secondary text that is no longer current (a stale range line, once it is large text): fainter than muted (about
    /// 5.9:1) but still readable, at least 3:1 on the card in both themes: 3.54:1 light, 3.60:1 dark (WCAG contrast;
    /// VoltThemeTests checks the numbers).
    /// Android's Experimental badge (amber): 5.6:1 light, 8.9:1 dark on the card.
    static let lab = dynamic(0x8F5600, 0xF0A845)
    static let staleHex: (light: UInt32, dark: UInt32) = (0x878983, 0x75776F)
    static let stale = dynamic(staleHex.light, staleHex.dark)
    /// The same line where it is not large text (Android's 15 sp range line, under 18 pt up to Dynamic Type xxLarge):
    /// at least 4.5:1 on the card (4.66:1 light, 4.62:1 dark), still fainter than muted.
    static let staleSmallHex: (light: UInt32, dark: UInt32) = (0x737570, 0x878981)
    static let staleSmall = dynamic(staleSmallHex.light, staleSmallHex.dark)
    /// The stale colour for a text size: the 4.5:1 one until the 15 pt line is large text (18 pt and up, from
    /// Dynamic Type xxxLarge, where `.title3` grows 1.3 times: 19.5 pt).
    static func stale(for size: DynamicTypeSize) -> Color { size < .xxxLarge ? staleSmall : stale }
}

/// WCAG 2 contrast ratio of two sRGB colours (1...21).
func contrastRatio(_ a: UInt32, _ b: UInt32) -> Double {
    func linear(_ byte: UInt32) -> Double {
        let c: Double = Double(byte & 255) / 255
        if c <= 0.03928 { return c / 12.92 }
        return pow((c + 0.055) / 1.055, 2.4)
    }
    func luminance(_ hex: UInt32) -> Double {
        let r: Double = linear(hex >> 16)
        let g: Double = linear(hex >> 8)
        let b: Double = linear(hex)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
    let x: Double = luminance(a)
    let y: Double = luminance(b)
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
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
