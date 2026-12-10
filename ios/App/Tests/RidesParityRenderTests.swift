// Renders for Rides parity (lane R3): ride details' Phone & route (the GPS fixes line, the Acceleration group and the
// motion samples line, RidesScreen.phoneRide) and Compare two rides (its GPS distance and estimated ascent / descent lines,
// RidesScreen.showComparison), at 320 and 375 pt, default and largest text, dark. Written only when RENDER_DIR is set
// (remote-test.sh --renders). Synthetic rides only: the route is open ocean near 0.5 N, 160 W.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RidesParityRenderTests: XCTestCase {
    private static let wall: Int64 = 1_791_806_400_000
    private static let seconds = 300
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!

    override func setUp() {
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        suite = "volt-rides-parity-render-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-rides-parity-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        UserDefaults.standard.removeObject(forKey: "voltScroll")
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Two five-minute rides a day apart; the first has a phone recording (fixes and pressure every second, the scooter's
    /// speed, motion summaries), the second none.
    private func seed() throws -> (phone: String, plain: String) {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        var ids: [String] = []
        for (i, name) in ["Harbour loop", "Errand"].enumerated() {
            let wall = Self.wall + Int64(i) * 86_400_000
            let id = try library.start(scooterId: "UT5", label: name, wallMs: wall, monoMs: 1000)
            for s in 0..<Self.seconds {
                let mono = 1000 + Int64(s) * 1000
                let kmh = 18 + 4 * sin(Double(s) / 20)
                try library.sample(wallMs: wall + Int64(s) * 1000, monoMs: mono, readings: [
                    ("voltage_v", RideJournal.Reading(number: 52 - Double(s) * 0.004, unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
                    ("current_a", RideJournal.Reading(number: 3 + kmh * 0.5, unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
                    ("speed_kmh", RideJournal.Reading(number: kmh, updatedMonoMs: mono)),
                    ("battery_percent", RideJournal.Reading(number: (84 - Double(s) / 45.0).rounded(.down), updatedMonoMs: mono)),
                    ("odometer_km", RideJournal.Reading(number: 812.3 + (Double(s) * 20 / 360.0).rounded(.down) / 10, updatedMonoMs: mono))])
            }
            _ = try library.stop(wallMs: wall + Int64(Self.seconds) * 1000, monoMs: 1000 + Int64(Self.seconds) * 1000)
            ids.append(id)
        }
        try seedPhone(ids[0], wall: Self.wall, mono: 1000)
        return (ids[0], ids[1])
    }

    /// The phone journal: a fix and a pressure reading each second heading north-east at about 20 km/h over a gentle rise
    /// and fall, the scooter's speed each second, and a motion summary every ten seconds (50 samples, its linear peak).
    private func seedPhone(_ id: String, wall w0: Int64, mono m0: Int64) throws {
        let journal = try PhoneRideJournal(directory: root.appendingPathComponent("phone-rides", isDirectory: true))
        try journal.start(id, wallMs: w0 + 800, monoMs: m0 + 800)
        var rows = ""
        for t in 1..<Self.seconds {
            let wall = w0 + Int64(t) * 1000, mono = m0 + Int64(t) * 1000
            let step = Double(t) * 5.5 / 111_195.0
            let speed = 5.5 + 1.5 * sin(Double(t) / 40)
            rows += PhoneRideJournal.row("GPS", wall, mono, [.double(0.5 + step), .double(-160.0 + step * 0.6), .double(4.0), .double(speed),
                                                              .double(0.4), .double(12.0 + 6 * sin(Double(t) / 150)), .double(3.0)])
            rows += PhoneRideJournal.row("PRESSURE", wall + 100, mono + 100, [.double(1013.25 - 0.7 * sin(Double(t) / 150))])
            let kmh = 18 + 4 * sin(Double(t) / 20)
            rows += PhoneRideJournal.row("TELEMETRY", wall + 200, mono + 200, [.double(kmh), .double(300 + 40 * sin(Double(t) / 20)), .double(84),
                                                                                .long(mono + 150), .long(mono + 150), .long(mono - 400)])
            if t % 10 == 0 { rows += PhoneRideJournal.row("MOTION", wall + 300, mono + 300, [.int(50), .double(1.2 + 0.9 * sin(Double(t) / 33))]) }
        }
        try journal.appendBatch(id, journal: rows, motion: "")
        try journal.stop(id, wallMs: w0 + Int64(Self.seconds) * 1000, monoMs: m0 + Int64(Self.seconds) * 1000)
    }

    private static let widths: [CGFloat] = [320, 375]
    private static let sizes: [(String, DynamicTypeSize)] = [("default", .large), ("largest", .accessibility5)]

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let ids = try seed()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin { model.rides.storageReady && model.rides.history == .loaded }
        // Ride details from the warning codes down (the DEBUG -voltScroll bottom render: no heading, map, chart or tiles),
        // so Phone & route sits at the top.
        UserDefaults.standard.set("bottom", forKey: "voltScroll")
        for width in Self.widths {
            for (label, size) in Self.sizes {
                let page = NavigationStack { RideDetailView(id: ids.phone) }
                    .environment(\.searchPage, Route.rideDetailPage)
                    .environment(\.scenePhase, .active)
                    .environment(\.dynamicTypeSize, size)
                    .environmentObject(model).environmentObject(Router())
                let image = render(page, width, size, settle: 2.0)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("ride-detail-phone-\(Int(width))-\(label).png"))
            }
        }
        UserDefaults.standard.removeObject(forKey: "voltScroll")
        // Compare two rides: the first with a phone recording, the second without.
        let summaries = model.rides.rides
        let a = try XCTUnwrap(summaries.first { $0.id == ids.phone }), b = try XCTUnwrap(summaries.first { $0.id == ids.plain })
        for width in Self.widths {
            for (label, size) in Self.sizes {
                let sheet = ComparisonSheet(a: a, b: b, units: UnitPreferences.unitsDefault)
                    .environment(\.dynamicTypeSize, size)
                    .environmentObject(model).environmentObject(Router())
                let image = render(sheet, width, size, settle: 2.0)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("ride-compare-\(Int(width))-\(label).png"))
            }
        }
    }

    /// p54 C1a: Compare two rides as Android's full page (fixed title, Done at its foot, columns 1.2 : 1 : 1) and the full
    /// ride chart's plain load status (All samples; Preview · Retry when the phone journal can't be read), each as the
    /// phone's whole screen at 375 x 667 and 393 x 852, default, xxxLarge and AX5 text, dark; light at 393 default; one
    /// wide (700 pt) compare. Written only when RENDER_DIR is set.
    @MainActor
    func testP54Renders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let ids = try seed()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin { model.rides.storageReady && model.rides.history == .loaded }
        let summaries = model.rides.rides
        let a = try XCTUnwrap(summaries.first { $0.id == ids.phone }), b = try XCTUnwrap(summaries.first { $0.id == ids.plain })
        let points = try XCTUnwrap(try RideLibrary(directory: root.appendingPathComponent("rides")).trend(ids.phone))
        let phone = try PhoneTrack.load(id: ids.phone, raw: model.rides.phoneDirectory.appendingPathComponent(ids.phone + "-phone.csv"))
        settings.set(["power_w", "speed_kmh", "gps_speed"], forKey: RideChartPanel.choiceKey)
        let screens: [(CGFloat, CGFloat)] = [(375, 667), (393, 852)]
        let sizes: [(String, DynamicTypeSize)] = [("default", .large), ("xxxl", .xxxLarge), ("ax5", .accessibility5)]
        var shots: [(String, AnyView, CGFloat, CGFloat, DynamicTypeSize, UIUserInterfaceStyle)] = []
        func compare() -> AnyView { AnyView(ComparisonSheet(a: a, b: b, units: UnitPreferences.unitsDefault)) }
        func chart() -> AnyView {
            AnyView(RideChartFullView(id: ids.phone, ride: a, preview: points, phone: phone, units: "km", settings: settings, rides: model.rides))
        }
        for (w, h) in screens {
            for (label, size) in sizes {
                shots.append(("p54-compare-\(Int(w))-\(label)-dark", compare(), w, h, size, .dark))
                shots.append(("p54-chart-full-\(Int(w))-\(label)-dark", chart(), w, h, size, .dark))
            }
        }
        shots.append(("p54-compare-393-default-light", compare(), 393, 852, .large, .light))
        shots.append(("p54-chart-full-393-default-light", chart(), 393, 852, .large, .light))
        shots.append(("p54-compare-700-default-dark", compare(), 700, 840, .large, .dark))
        for shot in shots {
            let image = wholeScreen(shot.1, model, shot.2, shot.3, shot.4, shot.5)
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(shot.0 + ".png"))
        }
        // The phone journal can't be read (a folder where the file should be): the load fails, Preview · Retry.
        let journal = model.rides.phoneDirectory.appendingPathComponent(ids.phone + "-phone.csv")
        try FileManager.default.removeItem(at: journal)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        for (label, size) in [("default", DynamicTypeSize.large), ("ax5", .accessibility5)] {
            let image = wholeScreen(chart(), model, 393, 852, size, .dark)
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("p54-chart-full-retry-393-\(label)-dark.png"))
        }
    }

    /// p54 R1b (#1077 F03): Compare with a ride message up: it floats above the foot's Done, never over it. 375 x 667 and
    /// 393 x 852, default, xxxLarge and AX5 text, dark; light at 393 default. Written only when RENDER_DIR is set.
    @MainActor
    func testR1bCompareMessageAboveDoneRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let ids = try seed()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin { model.rides.storageReady && model.rides.history == .loaded }
        let summaries = model.rides.rides
        let a = try XCTUnwrap(summaries.first { $0.id == ids.phone }), b = try XCTUnwrap(summaries.first { $0.id == ids.plain })
        var shots: [(String, CGFloat, CGFloat, DynamicTypeSize, UIUserInterfaceStyle)] = []
        for (w, h) in [(CGFloat(375), CGFloat(667)), (393, 852)] {
            for (label, size) in [("default", DynamicTypeSize.large), ("xxxl", .xxxLarge), ("ax5", .accessibility5)] {
                shots.append(("r1b-compare-message-\(Int(w))-\(label)-dark", w, h, size, .dark))
            }
        }
        shots.append(("r1b-compare-message-393-default-light", 393, 852, .large, .light))
        for shot in shots {
            model.rides.notifyLong(L.ridePausedStorage)
            let image = wholeScreen(AnyView(ComparisonSheet(a: a, b: b, units: UnitPreferences.unitsDefault)), model, shot.1, shot.2, shot.3, shot.4)
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(shot.0 + ".png"))
        }
    }

    /// One whole screen as the phone shows it (no stitching): the view in a window of that size.
    @MainActor
    private func wholeScreen(_ view: AnyView, _ model: AppModel, _ width: CGFloat, _ height: CGFloat, _ type: DynamicTypeSize,
                          _ style: UIUserInterfaceStyle) -> UIImage {
        let host = UIHostingController(rootView: view
            .environment(\.dynamicTypeSize, type)
            .environmentObject(model)
            .environmentObject(Router()))
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(type)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(2.5)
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

    /// The whole scrolling page: a window 1,200 pt tall (a taller one exceeds the simulator's snapshot size and draws
    /// nothing), scrolled a visible height at a time from the top, the strips stacked into one picture.
    @MainActor
    private func render<V: View>(_ view: V, _ width: CGFloat, _ type: DynamicTypeSize, settle: TimeInterval) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = .dark
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 1200))
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(settle)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let bounds = host.view.bounds
        func shot() -> UIImage {
            UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in host.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        }
        func settleScroll() {
            let pause = Date().addingTimeInterval(0.3)
            while Date() < pause { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        func crop(_ picture: UIImage, _ y: CGFloat, _ height: CGFloat) -> UIImage {
            let cg = picture.cgImage!.cropping(to: CGRect(x: 0, y: y * format.scale, width: width * format.scale, height: height * format.scale))!
            return UIImage(cgImage: cg, scale: format.scale, orientation: .up)
        }
        // The page fills in after it appears (ride details: its skeleton, then the ride). The hosted window's views only
        // catch up when a screen update is forced, so until a shot the scroll view still held the 456 pt skeleton and no
        // scroll view was taller than the window. Draw (and discard) a shot every quarter second until the scroll content
        // keeps one height for a second.
        var filled: CGFloat = -1, steady = Date()
        let limit = Date().addingTimeInterval(20)
        while Date() < limit {
            _ = shot()
            let now = Self.scrollView(in: host.view, scrolling: false)?.contentSize.height ?? 0
            if now != filled { filled = now; steady = Date() } else if Date().timeIntervalSince(steady) >= 1 { break }
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        NSLog("RidesParityRenderTests: %ld pt wide, %.1f pt of content", Int(width), filled)
        // When the content fits under the navigation bar, one shot is the page.
        guard let scroll = Self.scrollView(in: host.view) else {
            let image = shot()
            window.isHidden = true
            window.rootViewController = nil
            return image
        }
        // Content y c shows at host y frameY + c - offset (offset counted from the content's top). The shots step one
        // visible height at a time from the top; the bars above and below come from the first and last shots.
        let frameY = scroll.convert(scroll.bounds, to: host.view).minY
        // Covered: the navigation bar at the top; nothing at the bottom (no bottom button, and a bare window has no home
        // indicator). The bottom insets can't be used: the bottom-anchored page reports a filler safe area and inset there
        // (1,153 pt), which would leave no visible height.
        let insetTop = scroll.adjustedContentInset.top, insetBottom: CGFloat = 0
        let visible = scroll.bounds.height - insetTop - insetBottom, total = scroll.contentSize.height
        NSLog("RidesParityRenderTests: top inset %.1f, visible %.1f (reported bottom inset %.1f)", insetTop, visible,
              scroll.adjustedContentInset.bottom)
        var strips: [UIImage] = []
        var shown: CGFloat = 0, top: UIImage?, last: UIImage?
        while shown < total && visible > 0 && strips.count < 40 {
            let offset = min(shown, max(0, total - visible))
            scroll.setContentOffset(CGPoint(x: 0, y: offset - insetTop), animated: false)
            settleScroll()
            let picture = shot()
            if top == nil { top = picture }
            let end = min(total, offset + visible)
            strips.append(crop(picture, frameY + insetTop + shown - offset, end - shown))
            shown = end
            last = picture
        }
        let head = frameY + insetTop, foot = bounds.height - (frameY + insetTop + visible)
        let height = head + total + max(0, foot)
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            if head > 0 { crop(top!, 0, head).draw(at: .zero) }
            var y = head
            for strip in strips { strip.draw(at: CGPoint(x: 0, y: y)); y += strip.size.height }
            if foot > 0 { crop(last!, bounds.height - foot, foot).draw(at: CGPoint(x: 0, y: y)) }
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    /// The page's own scroll view: the tallest one whose content doesn't fit under the navigation bar (with `scrolling`
    /// false, the tallest one even if its content fits).
    private static func scrollView(in view: UIView, scrolling: Bool = true) -> UIScrollView? {
        var best: UIScrollView?
        var queue = [view]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let s = v as? UIScrollView, !scrolling || s.contentSize.height + s.adjustedContentInset.top > s.bounds.height + 1,
               s.contentSize.height > (best?.contentSize.height ?? 0) { best = s }
            queue.append(contentsOf: v.subviews)
        }
        return best
    }
}
