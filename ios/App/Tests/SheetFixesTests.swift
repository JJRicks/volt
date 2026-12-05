// The sheets parity checkpoint's small fixes (#sheets, Dec 5 2026): Dashboard layout's Columns row keeps all seven
// choices in sight at every phone width and text size (G16), and a restored layout says so in Android's words (G07).
// Home's quick-action caution (G02) is in HomeTests; the whole-word rows (G01) are in WholeWordTests.
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SheetFixesTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-sheet-fixes-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
    }

    override func tearDown() {
        VoltTextScale.contentSize = .large
        settings.removePersistentDomain(forName: suite)
    }

    /// The row's size when offered this width, at this text size.
    private func fitted(_ width: CGFloat, _ size: DynamicTypeSize) -> CGSize {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        let host = UIHostingController(rootView: DashboardColumnChoices(usable: 6, selected: 5) { _, _ in }
            .environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width, height: 4000))
    }

    /// G16: never wider than the room it's given (the ViewThatFits ladder's last rung would overflow), from a 320 pt
    /// phone's list row to a Pro Max's, at default text and the largest; one row where the old chips were cut.
    func testColumnChoicesFitEveryWidth() {
        for width: CGFloat in [240, 262, 280, 300, 313, 335, 353, 380] {
            for size: DynamicTypeSize in [.large, .xxxLarge, .accessibility3, .accessibility5] {
                let fit = fitted(width, size)
                XCTAssertLessThanOrEqual(fit.width, width + 0.5, "\(width) pt at \(size): \(fit)")
            }
        }
        // At default text a 393 pt phone's list row (393 less the inset list's sides) holds all seven on one line.
        XCTAssertLessThan(fitted(313, .large).height, 70, "one row at 393 pt")
    }

    /// G07: a restore says Restored “name” (DashboardScreen.restoreLayoutSlot's toast), with the slot's shown name.
    func testARestoredLayoutIsNamed() throws {
        let c = model.startSimulation()
        clock.advance(4_000)
        let editor = model.widgetsEditor(for: c)
        XCTAssertTrue(editor.saveSlot(1, typed: "Commute", shown: ""))
        let saved = try XCTUnwrap(editor.config.slot(1))
        XCTAssertEqual(WidgetsLayoutSheet.restoredWords(saved, 1), TextCatalog.string("dashboard_restored", "Commute"))
        XCTAssertEqual(WidgetsLayoutSheet.restoredWords(saved, 1), "Restored \u{201C}Commute\u{201D}")
    }
}
