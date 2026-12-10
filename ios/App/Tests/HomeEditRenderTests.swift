// RA1a renders (RENDER_DIR only; remote-test.sh --renders): Widgets Home of the parked simulation as the owner sees it,
// at 375, 393 and 440 pt, dark and light, default and the largest text: viewing (the header's RIDE and pencil, the dock:
// A1-A3, A17, A20, its items held), editing with a card lifted (Done, the editor bars' line glyphs, the lifted card at
// full content: A6, A17, A18), and Restore defaults' notice (A11). The iPhone Duo open (951 x 669) shows the wide dock
// (A22). The reveal's glow and the removal ghost are drawn frozen at their peak (A9, A10).
// ra1a-<scene>-<width>-<scheme>-<text>.png

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeEditRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-ra1a-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: UserDefaults(suiteName: suite)!,
                         makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        model.setWidgetsHome(true)
        let c = model.startSimulation(charge: SimulationScene.Charge(pluggedIn: false))
        clock.advance(6_000)
        let editor = model.widgetsEditor(for: c)
        var shots: [(CGFloat, CGFloat, String, DynamicTypeSize)] = []
        for width: CGFloat in [375, 393, 440] {
            shots.append((width, 852, "default", .large))
            shots.append((width, 852, "largest", .accessibility5))
        }
        shots.append((951, 669, "duo", .large))
        for (width, height, tag, type) in shots {
            for scheme in [ColorScheme.dark, .light] {
                let name = "\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                editor.endEditing()
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: false), out, "ra1a-viewing-" + name)
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: true), out, "ra1a-held-" + name)
                editor.toggleEditing()
                if let widget = editor.config.widgets.first(where: { $0.type == "ride" }) ?? editor.config.widgets.last {
                    editor.begin(widget, resize: false)
                }
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: false), out, "ra1a-editing-" + name)
                editor.cancelGesture()
                if tag != "duo" {
                    editor.restoreDefaults()
                    try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: false), out, "ra1a-notice-" + name)
                }
            }
        }
        editor.endEditing()
        for scheme in [ColorScheme.dark, .light] {
            try write(draw(Frozen().environmentObject(model), size: CGSize(width: 375, height: 320), scheme: scheme, type: .large),
                      out, "ra1a-glow-ghost-375-\(scheme == .dark ? "dark" : "light")")
        }
        c.close()
    }

    /// The reveal's glow at its peak round a card, and the removal ghost halfway (its puffs at full bloom).
    private struct Frozen: View {
        var body: some View {
            HStack(spacing: 20) {
                card.overlay { WidgetRevealGlow(strength: 1) }
                card.modifier(WidgetRemovalGhostLook(t: 0.54))
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VoltPalette.background)
        }
        private var card: some View {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface)
                .overlay(Text("Battery").font(VoltType.body.font).foregroundStyle(VoltPalette.text).opacity(0.4))
                .frame(width: 150, height: 118)
        }
    }

    private func write(_ image: UIImage, _ dir: URL, _ name: String) throws {
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(name + ".png"))
    }

    @MainActor
    private func drawPage(width: CGFloat, height: CGFloat, type: DynamicTypeSize, scheme: ColorScheme, held: Bool) -> UIImage {
        let page = NavigationStack { HomeScreen() }
            .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
            .environment(\.dynamicTypeSize, type)
            .environment(\.voltPressHeld, held)
        return draw(page, size: CGSize(width: width, height: height), scheme: scheme, type: type)
    }

    @MainActor
    private func draw<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, type: DynamicTypeSize) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = PageHeaderRenderTests.sceneWindow(width: size.width, height: size.height)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(1.0)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
