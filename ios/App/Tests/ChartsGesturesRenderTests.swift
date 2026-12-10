// Renders for the charts and charging gestures parity lane (RC1, Dec 9 2026): the charge recording chart inline and
// expanded with a cursor, a ride's readings chart inline and full (power, wheel speed and energy per distance, with low
// speed stretches), the charging hero's tiles (and, after RC1, the time tile's tooltip and the estimate tip's pills), at 375
// and 320 pt, dark and light, default text. Written only when RENDER_DIR is set (remote-test.sh --renders). Synthetic rides
// and charges only.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ChartsGesturesRenderTests: XCTestCase {
    private static let wall: Int64 = 1_791_806_400_000
    private static let seconds = 300
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!

    override func setUp() {
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        suite = "volt-rc1-render-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-rc1-render-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        settings.removePersistentDomain(forName: suite)
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// A five-minute ride: a slow start and a stop in the middle (under 3 km/h, where energy per distance has no value).
    private func seedRide() throws -> (RideLibrary, String) {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let id = try library.start(scooterId: "UT5", label: "Harbour loop", wallMs: Self.wall, monoMs: 1000)
        for s in 0..<Self.seconds {
            let mono = 1000 + Int64(s) * 1000
            let slow = s < 20 || (s >= 140 && s < 170)
            let kmh = slow ? 1.5 : 18 + 4 * sin(Double(s) / 20)
            try library.sample(wallMs: Self.wall + Int64(s) * 1000, monoMs: mono, readings: [
                ("voltage_v", RideJournal.Reading(number: 52 - Double(s) * 0.004, unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("current_a", RideJournal.Reading(number: slow ? 0.6 : 3 + kmh * 0.5, unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("speed_kmh", RideJournal.Reading(number: kmh, updatedMonoMs: mono)),
                ("battery_percent", RideJournal.Reading(number: (84 - Double(s) / 45.0).rounded(.down), updatedMonoMs: mono)),
                ("odometer_km", RideJournal.Reading(number: 812.3 + (Double(s) * 20 / 360.0).rounded(.down) / 10, updatedMonoMs: mono))])
        }
        _ = try library.stop(wallMs: Self.wall + Int64(Self.seconds) * 1000, monoMs: 1000 + Int64(Self.seconds) * 1000)
        return (library, id)
    }

    /// A charge to full on a stock charger (the charging renders' journal), read back as the history's chart reads it.
    private func seedCharge() throws -> ChargeSessionStore.HistorySession {
        let folder = root.appendingPathComponent("charge-recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let journal = ChargeRenders.full("render-profile", 1_795_000_000_000, from: 30, charger: "STOCK", seed: 0)
        try Data(journal.0.utf8).write(to: folder.appendingPathComponent("00000000-0000-4000-8000-000000000001.csv"))
        return try XCTUnwrap(try ChargeLibrary(directory: folder).recordings("render-profile").first)
    }

    private static let widths: [CGFloat] = [375, 320]
    private static let styles: [(String, UIUserInterfaceStyle)] = [("dark", .dark), ("light", .light)]

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let (library, id) = try seedRide()
        let points = try library.trend(id)
        settings.set(["power_w", "speed_kmh", "wh_per_distance"], forKey: RideChartPanel.choiceKey)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin { model.rides.storageReady && model.rides.history == .loaded }
        let ride = try XCTUnwrap(model.rides.rides.first { $0.id == id })
        let charge = try seedCharge()
        // 40 minutes into the charge: the readings and the cursor there.
        let cursor: Int64 = 2_400_000
        for width in Self.widths {
            for (label, style) in Self.styles {
                let name = "\(Int(width))-\(label)"
                try png(ScrollView { ChargePanel(session: charge, opening: (nil, cursor)).padding(.horizontal, 16) }
                            .background(VoltPalette.background),
                        width: width, height: 760, style: style, to: out.appendingPathComponent("rc1-charge-inline-\(name).png"))
                try png(ChargePanel(session: charge, full: true, opening: (nil, cursor), fullHeight: 700).frame(height: 700)
                            .background(VoltPalette.background),
                        width: width, height: 700, style: style, to: out.appendingPathComponent("rc1-charge-expanded-\(name).png"))
                try png(ScrollView {
                            RideChartPanel(points: points, ride: ride, units: "km", settings: settings).padding(.horizontal, 16)
                        }.background(VoltPalette.background),
                        width: width, height: 760, style: style, to: out.appendingPathComponent("rc1-ride-inline-\(name).png"))
                try png(RideChartFullView(id: id, ride: ride, preview: points, units: "km", settings: settings, rides: model.rides),
                        width: width, height: 760, style: style, settle: 2.5, to: out.appendingPathComponent("rc1-ride-full-\(name).png"))
                try png(ScrollView {
                            ChargingHero(display: .layoutStandIn(), preferred: ChargeTimeReadings.LIMIT, switchTime: {}).padding(.horizontal, 16)
                        }.background(VoltPalette.background),
                        width: width, height: 520, style: style, to: out.appendingPathComponent("rc1-charging-hero-\(name).png"))
                // The time tile's long press: Android's tooltip, held for the picture.
                ChargingHero.rendersTooltip = true
                try png(ScrollView {
                            ChargingHero(display: .layoutStandIn(), preferred: ChargeTimeReadings.LIMIT, switchTime: {})
                                .padding(.horizontal, 16).padding(.top, 90)
                        }.background(VoltPalette.background),
                        width: width, height: 600, style: style, to: out.appendingPathComponent("rc1-charging-hero-tooltip-\(name).png"))
                ChargingHero.rendersTooltip = false
                // The estimate tip in its place under the tiles: its start on the time tile's (EstimateTipSlot).
                try png(ScrollView {
                            ChargingHero(display: .layoutStandIn(), preferred: ChargeTimeReadings.LIMIT, switchTime: {},
                                         below: { _ in AnyView(EstimateTipPlaced(tip: .noRecordings) {}) })
                                .padding(.horizontal, 16)
                        }.background(VoltPalette.background),
                        width: width, height: 600, style: style, to: out.appendingPathComponent("rc1-charging-hero-tip-\(name).png"))
                // The estimate tips' pills: each at full width, then in rooms that take the short words and the icon alone.
                try png(VStack(alignment: .leading, spacing: 0) {
                            ForEach(ChargeEstimateTip.Tip.allCases, id: \.self) { tip in EstimateTipPill(tip: tip) {} }
                            EstimateTipPill(tip: .keepOn) {}.frame(width: 170, alignment: .leading)
                            EstimateTipPill(tip: .keepOn) {}.frame(width: 60, alignment: .leading)
                        }
                        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(VoltPalette.background),
                        width: width, height: 320, style: style, to: out.appendingPathComponent("rc1-estimate-tip-\(name).png"))
            }
        }
    }

    @MainActor
    private func png<V: View>(_ view: V, width: CGFloat, height: CGFloat, style: UIUserInterfaceStyle, settle: TimeInterval = 1.2,
                              to url: URL) throws {
        // The window measured at the root, as the app's AppSession does (Android's tooltip keeps to it).
        let host = UIHostingController(rootView: view.modifier(VoltWindowReader()).environmentObject(Router()))
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(settle)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let bounds = host.view.bounds
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in host.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        window.isHidden = true
        window.rootViewController = nil
        try XCTUnwrap(image.pngData()).write(to: url)
    }
}
