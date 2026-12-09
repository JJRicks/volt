// Widgets Home being edited: each card's editor bar and resize corner (DashboardScreen's Tile.cornerHandle and
// CornerMark). Renders of the simulated UT5 MAX's default dashboard in edit mode at 320 and 375 pt, default and largest
// text, dark and light, written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetCornerHandleTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widget-corner-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let (editor, live) = editing()
        for (name, width, type) in TestRenderPNG.sizes {
            for scheme in [ColorScheme.dark, .light] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(
                    "widgets-edit-corner-\(name)-\(scheme == .dark ? "dark" : "light").png")
                try TestRenderPNG.png(page(editor, live), width: width, type: type, to: url, scheme: scheme)
            }
        }
    }

    /// The simulation's default dashboard, being edited.
    @MainActor
    private func editing() -> (WidgetsEditor, ScooterConnection) {
        let live = model.startSimulation()
        clock.advance(6_000)
        let editor = model.widgetsEditor(for: live)
        if !editor.editing { editor.toggleEditing() }
        XCTAssertTrue(editor.editing)
        return (editor, live)
    }

    /// The grid's top in the drawing.
    static let top: CGFloat = 12

    /// Home's grid as the page shows it: the page's sides, 12 pt down, on the page's background, from the drawing's top
    /// left (safe areas ignored, so the cards are where the test expects them).
    @MainActor
    private func page(_ editor: WidgetsEditor, _ c: ScooterConnection) -> some View {
        WidgetsGrid(editor: editor, state: DashboardState(c), connection: c, actions: WidgetActions())
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.top, WidgetCornerHandleTests.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(VoltPalette.background)
            .ignoresSafeArea()
            .environmentObject(model)
    }
}
