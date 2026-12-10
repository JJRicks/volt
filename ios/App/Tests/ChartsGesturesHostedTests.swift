// The charts and charging gestures lane (RC1) in a window, #1043 round 1: VoiceOver's double tap on the charging time
// tile switches the time again (F04), and the full ride chart keeps its page (the scroll view and the touch surface, so
// a scrolled page and a pinch in progress) when all samples arrive (F06). Synthetic rides only.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ChartsGesturesHostedTests: XCTestCase {
    private static let wall: Int64 = 1_791_806_400_000
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!
    private var window: UIWindow?

    override func setUp() {
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        suite = "volt-rc1-hosted-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-rc1-hosted-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        settings.removePersistentDomain(forName: suite)
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func spin(until: () -> Bool, timeout: TimeInterval = 20) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// The view in a window of the test host's scene: a frame-only window draws its first layout and never a change
    /// after it (as DataScrollResetTests found), so a page rebuilt by a state change would go unseen there.
    @MainActor
    private func show<V: View>(_ view: V, width: CGFloat, height: CGFloat) throws -> UIView {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        spin(until: { scene() != nil }, timeout: 10)
        let host = UIHostingController(rootView: view.modifier(VoltWindowReader()).environmentObject(Router()))
        let window = UIWindow(windowScene: try XCTUnwrap(scene(), "the test host's scene"))
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        self.window = window
        spin(0.8)
        return host.view
    }

    /// Every view under `view`, depth first.
    private func views(under view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + views(under: $0) } }

    // MARK: VoiceOver's double tap on the time tile (F04)

    @MainActor
    func testVoiceOverDoubleTapSwitchesTheTimeTile() throws {
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        var switched = 0
        let page = try show(ChargingHero(display: .layoutStandIn(), preferred: ChargeTimeReadings.LIMIT, switchTime: { switched += 1 })
                            .padding(.horizontal, 16),
                        width: 375, height: 600)
        let elements = TestAccessibility.elements(in: page)
        let tile = try XCTUnwrap(elements.first { TestAccessibility.identifier($0) == "charging-time-tile" }
                                     ?? elements.first { ($0.accessibilityCustomActions ?? []).contains { $0.name == ChargingText.timeSwitch } },
                                 "the time tile is one VoiceOver element (\(elements.count) looked at)")
        XCTAssertTrue((tile.accessibilityCustomActions ?? []).contains { $0.name == ChargingText.timeSwitch },
                      "the Switch time action stays")
        XCTAssertTrue(tile.accessibilityActivate(), "a double tap activates the tile")
        spin(until: { switched > 0 }, timeout: 2)
        XCTAssertEqual(switched, 1, "a double tap switches the time, as a tap does")
    }

    // MARK: the full chart when all samples arrive (F06)

    /// A five-minute ride, a reading a second.
    private func seedRide() throws -> (RideLibrary, String) {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let id = try library.start(scooterId: "UT5", label: "Harbour loop", wallMs: Self.wall, monoMs: 1000)
        for s in 0..<300 {
            let mono = 1000 + Int64(s) * 1000
            let kmh = 18 + 4 * sin(Double(s) / 20)
            try library.sample(wallMs: Self.wall + Int64(s) * 1000, monoMs: mono, readings: [
                ("voltage_v", RideJournal.Reading(number: 52 - Double(s) * 0.004, unit: "V", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("current_a", RideJournal.Reading(number: 3 + kmh * 0.5, unit: "A", sourceCmd: 0x72, updatedMonoMs: mono)),
                ("speed_kmh", RideJournal.Reading(number: kmh, updatedMonoMs: mono)),
                ("battery_percent", RideJournal.Reading(number: (84 - Double(s) / 45.0).rounded(.down), updatedMonoMs: mono))])
        }
        _ = try library.stop(wallMs: Self.wall + 300_000, monoMs: 301_000)
        return (library, id)
    }

    @MainActor
    func testTheFullChartKeepsItsPageWhenAllSamplesArrive() throws {
        let (library, id) = try seedRide()
        let points = try library.trend(id)
        settings.set(["power_w", "speed_kmh"], forKey: RideChartPanel.choiceKey)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin(until: { model.rides.storageReady && model.rides.history == .loaded })
        let ride = try XCTUnwrap(model.rides.rides.first { $0.id == id })
        // The status pill says when all samples are drawn (read as VoiceOver would).
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        // The full load waits on the chart queue while the page is scrolled.
        RideController.chartQueue.suspend()
        var held = true
        defer { if held { RideController.chartQueue.resume() } }
        // 320 by 480: the page doesn't fit, so it scrolls with the chart at its fixed height.
        let page = try show(RideChartFullView(id: id, ride: ride, preview: points, units: "km", settings: settings, rides: model.rides),
                        width: 320, height: 480)
        func status() -> String? {
            TestAccessibility.elements(in: page).first { TestAccessibility.identifier($0) == "ride-chart-full-status" }?.accessibilityLabel
        }
        XCTAssertEqual(status(), L.ridesFullLoading, "the preview while the full load waits")
        // The page's scroll view (the one that scrolls up and down) and the chart's touch surface (the view with the pinch).
        func pages() -> [UIScrollView] {
            views(under: page).compactMap { $0 as? UIScrollView }.filter { $0.contentSize.height > $0.bounds.height + 40 }
        }
        func surfaces() -> [UIView] {
            views(under: page).filter { $0.gestureRecognizers?.contains { $0 is UIPinchGestureRecognizer } ?? false }
        }
        let scroll = try XCTUnwrap(pages().first, "the page scrolls")
        let surface = try XCTUnwrap(surfaces().first, "the chart's touch surface")
        XCTAssertEqual(pages().count, 1)
        XCTAssertEqual(surfaces().count, 1)
        scroll.setContentOffset(CGPoint(x: 0, y: 40), animated: false)
        spin(0.2)
        // The full load answers: its journal read (the rides queue, already waiting on the chart queue), its series built
        // (the chart queue), its answer on main; each queue keeps its order, so a mark sent after it lands after it.
        var read = false
        model.rides.queue.async { DispatchQueue.main.async { read = true } }
        spin(until: { read }, timeout: 5)
        XCTAssertTrue(read)
        RideController.chartQueue.resume()
        held = false
        var answered = false
        RideController.chartQueue.async { DispatchQueue.main.async { answered = true } }
        spin(until: { answered }, timeout: 5)
        XCTAssertTrue(answered)
        // The crossfade's 0.22 s run ends.
        spin(1.0)
        XCTAssertEqual(status(), L.ridesAllSamplesDescription, "all samples drawn")
        // One page, the same one, where it was scrolled (a page rebuilt shows a second scroll view while it fades in,
        // then only its own, at the top); one touch surface, the same one.
        let now = pages()
        XCTAssertEqual(now.count, 1, "one page: \(now.map { "\(Int($0.contentOffset.y)) of \(Int($0.contentSize.height))" })")
        XCTAssertTrue(now.first === scroll, "the same scroll view")
        XCTAssertEqual(now.first?.contentOffset.y ?? -1, 40, accuracy: 0.5, "the page stays where it was scrolled")
        XCTAssertEqual(surfaces().count, 1, "one touch surface")
        XCTAssertTrue(surfaces().first === surface, "the same touch surface: a pinch in progress goes on")
    }

    /// p54 C1a (C.md N4): the full chart's status is plain text that's always there. A phone journal that's there but
    /// can't be read fails the load as Android's does (loadSnapshot's IOException): Preview · Retry, tappable, never
    /// "All samples" and never hidden; once the journal reads, Retry draws every sample.
    @MainActor
    func testAnUnreadablePhoneJournalOffersPreviewRetry() throws {
        let (library, id) = try seedRide()
        let points = try library.trend(id)
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        model.rides.open()
        spin(until: { model.rides.storageReady && model.rides.history == .loaded })
        let ride = try XCTUnwrap(model.rides.rides.first { $0.id == id })
        let phone = model.rides.phoneDirectory.appendingPathComponent(id + "-phone.csv")
        try FileManager.default.createDirectory(at: phone, withIntermediateDirectories: true)
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        let page = try show(RideChartFullView(id: id, ride: ride, preview: points, units: "km", settings: settings, rides: model.rides),
                            width: 393, height: 852)
        func status() -> NSObject? {
            TestAccessibility.elements(in: page).first { TestAccessibility.identifier($0) == "ride-chart-full-status" }
        }
        spin(until: { status()?.accessibilityLabel == L.ridesPreviewRetryDescription }, timeout: 10)
        XCTAssertEqual(status()?.accessibilityLabel, L.ridesPreviewRetryDescription, "the load failed: Preview · Retry")
        XCTAssertFalse(status()?.accessibilityTraits.contains(.notEnabled) ?? true, "Retry can be tapped")
        // The journal reads again; Retry loads every sample.
        try FileManager.default.removeItem(at: phone)
        XCTAssertTrue(status()?.accessibilityActivate() ?? false, "Retry")
        spin(until: { status()?.accessibilityLabel == L.ridesAllSamplesDescription }, timeout: 10)
        XCTAssertEqual(status()?.accessibilityLabel, L.ridesAllSamplesDescription, "all samples drawn")
        XCTAssertTrue(status()?.accessibilityTraits.contains(.notEnabled) ?? false, "nothing to retry")
    }
}

/// SwiftUI builds its VoiceOver elements only for an assistive client. In a test the app's accessibility automation is
/// turned on for that (as AccessibilitySnapshot's ASAccessibilityEnabler does), and put back after.
enum TestAccessibility {
    private typealias Getter = @convention(c) () -> Int32
    private typealias Setter = @convention(c) (Int32) -> Void
    private static let library: UnsafeMutableRawPointer? = {
        let path = "/usr/lib/libAccessibility.dylib"
        if let simulator = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"], let handle = dlopen(simulator + path, RTLD_NOW) {
            return handle
        }
        return dlopen(path, RTLD_NOW)
    }()

    private static func pair(_ get: String, _ set: String) -> (Getter, Setter)? {
        guard let library, let g = dlsym(library, get), let s = dlsym(library, set) else { return nil }
        return (unsafeBitCast(g, to: Getter.self), unsafeBitCast(s, to: Setter.self))
    }

    private static var switches: [(Getter, Setter)] {
        [pair("_AXSAutomationEnabled", "_AXSSetAutomationEnabled"),
         pair("_AXSApplicationAccessibilityEnabled", "_AXSApplicationAccessibilitySetEnabled")].compactMap { $0 }
    }

    /// Turns it on; returns what each switch was.
    @MainActor
    static func turnOn() -> [Int32] {
        let was = switches.map { $0.0() }
        for s in switches { s.1(1) }
        // Let UIKit load its accessibility support before anything is hosted.
        let end = Date().addingTimeInterval(0.5)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return was
    }

    static func restore(_ was: [Int32]) {
        for (s, value) in zip(switches, was) { s.1(value) }
    }

    /// Every accessibility element and view under `root`, depth first.
    @MainActor
    static func elements(in root: NSObject) -> [NSObject] {
        var out: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            out.append(object)
            var children: [Any] = []
            if let list = object.accessibilityElements {
                children += list
            } else {
                let count = object.accessibilityElementCount()
                if count != NSNotFound && count > 0 { children += (0..<count).compactMap { object.accessibilityElement(at: $0) } }
            }
            if let view = object as? UIView { children += view.subviews }
            for child in children { if let child = child as? NSObject { walk(child, depth + 1) } }
        }
        walk(root, 0)
        return out
    }

    static func identifier(_ object: NSObject) -> String? {
        guard object.responds(to: #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)) else { return nil }
        return object.value(forKey: "accessibilityIdentifier") as? String
    }
}
