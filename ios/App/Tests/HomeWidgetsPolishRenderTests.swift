// P54 H1 renders (RENDER_DIR only; remote-test.sh --renders): Widgets Home of the parked simulation at the sizes the
// census rows need beside HomeEditRenderTests' (375 / 393 / 440 at default and AX5): editing at xxxLarge (the tools row's
// line glyphs and outline, Undo / Redo, the rename pencil, the plain-heading name), viewing at 320 pt with the largest
// text (the overview's "Battery" on its line, the photo given way) and at 320 default (the photo kept).
// h1-<scene>-<width>-<scheme>-<text>.png

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeWidgetsPolishRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-h1-renders-\(UUID().uuidString)"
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
        for scheme in [ColorScheme.dark, .light] {
            let s = scheme == .dark ? "dark" : "light"
            editor.endEditing()
            try write(drawPage(width: 320, height: 1400, category: .accessibilityExtraExtraExtraLarge, scheme: scheme), out, "h1-viewing-320-\(s)-ax5")
            try write(drawPage(width: 320, height: 852, category: .large, scheme: scheme), out, "h1-viewing-320-\(s)-default")
            editor.toggleEditing()
            for width: CGFloat in [375, 393] {
                try write(drawPage(width: width, height: 852, category: .extraExtraExtraLarge, scheme: scheme), out, "h1-editing-\(Int(width))-\(s)-xxxl")
            }
        }
        editor.endEditing()
        c.close()
    }

    private func write(_ image: UIImage, _ dir: URL, _ name: String) throws {
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(name + ".png"))
    }

    @MainActor
    private func drawPage(width: CGFloat, height: CGFloat, category: UIContentSizeCategory, scheme: ColorScheme) -> UIImage {
        let type = DynamicTypeSize(category) ?? .large
        let page = NavigationStack { HomeScreen() }
            .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = category
        let window = PageHeaderRenderTests.sceneWindow(width: width, height: height)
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
