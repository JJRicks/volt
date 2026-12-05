// The window Volt is in and the display it's on, for the few rules that read them (Android's Configuration's
// screenWidthDp and screenHeightDp, and the window's display). Never UIScreen.main: on the iPhone Duo that's always
// the outer display, even while Volt is open on the inner one.

import SwiftUI
import UIKit

private struct VoltWindowKey: EnvironmentKey { static let defaultValue: CGSize = .zero }

extension EnvironmentValues {
    /// The whole window, safe areas included (zero where nothing measured it: read VoltScene.windowSize() then).
    var voltWindow: CGSize {
        get { self[VoltWindowKey.self] }
        set { self[VoltWindowKey.self] = newValue }
    }
}

/// Measures the window around the app's root (its size plus its safe-area insets, as RidingWindow does) and gives it to
/// everything under it, sheets included. A fold or a turn is read again at once; the measure never sizes the content.
struct VoltWindowReader: ViewModifier {
    @State private var size: CGSize = .zero
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self, of: { RidingWindow.size($0) }) { size = $0 }
            .environment(\.voltWindow, size)
    }
}

enum VoltScene {
    /// The window scene in front (active, else inactive, else the first).
    static func front() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first { $0.activationState == .foregroundInactive } ?? scenes.first
    }

    /// The display Volt's scene is on: on the iPhone Duo open, the inner one.
    static func screen() -> UIScreen? { front()?.screen }

    /// Volt's window: the scene's key window, else its first, else its display; zero with no scene.
    static func windowSize() -> CGSize {
        guard let scene = front() else { return .zero }
        let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first
        return window?.bounds.size ?? scene.screen.bounds.size
    }

    /// The window a view should lay out for: the measured one, else the scene's.
    static func window(_ measured: CGSize) -> CGSize { measured == .zero ? windowSize() : measured }
}
