// P54 C1b renders (Dec 10 2026): Record this charge (Volt's segmented choices, the 22 pt title, Cancel's outline), the
// charge recordings' Retry after a failed read (Volt's secondary button), and the estimate tip pill at rest and held
// (EstimateTipSlot's ripple). 375 and 393 pt; default, xxxLarge and AX5; dark and light. Written only when RENDER_DIR is
// set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ChargingPolishRenderTests: XCTestCase {
    private var suite: String!
    private var root: URL!

    override func setUp() {
        suite = "volt-c1b-render-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private static let widths: [CGFloat] = [375, 393]
    private static let types: [(String, DynamicTypeSize)] = [("default", .large), ("xxxl", .xxxLarge), ("ax5", .accessibility5)]
    private static let schemes: [ColorScheme] = [.dark, .light]

    @MainActor
    private func each(_ dir: String, _ name: String, _ view: @escaping () -> some View) throws {
        for width in Self.widths { for (tag, type) in Self.types { for scheme in Self.schemes {
            try TestRenderPNG.png(view(), width: width, type: type, to: URL(fileURLWithPath: dir)
                .appendingPathComponent("c1b-\(name)-\(Int(width))-\(tag)-\(scheme == .dark ? "dark" : "light").png"), scheme: scheme)
        } } }
    }

    @MainActor
    func testRenderRecordThisCharge() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: UserDefaults(suiteName: suite)!,
                             ridesRoot: root)
        try each(dir, "record-charge-none") { RecordChargeSheet(model: model, charges: model.charges).environmentObject(model) }
        try each(dir, "record-charge-stock") {
            RecordChargeSheet(model: model, charges: model.charges, selected: .stock).environmentObject(model)
        }
    }

    @MainActor
    func testRenderChargeRecordingsRetry() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        // A charge folder that can't be opened: the list's read fails, and the page offers Retry.
        let charges = ChargeRecordingController(root: root, settings: UserDefaults(suiteName: suite)!, clock: ManualScheduler(),
                                                makeLibrary: { _ in throw CocoaError(.fileReadUnknown) })
        try each(dir, "charge-recordings-retry") {
            NavigationStack { ChargeRecordingsView(charges: charges, profile: "UT5") }.environmentObject(Router())
        }
    }

    @MainActor
    func testRenderEstimateTipPressed() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        try each(dir, "estimate-tip") {
            VStack(alignment: .leading, spacing: 0) {
                EstimateTipPill(tip: .keepOn) {}
                EstimateTipPill(tip: .keepOn) {}.environment(\.voltPressHeld, true)
                EstimateTipPill(tip: .keepOn) {}.frame(width: 60, alignment: .leading).environment(\.voltPressHeld, true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .topLeading).background(VoltPalette.background)
        }
    }
}
