// Renders for the iPhone screen halves of Android 2.0.8's controls follow-up (#979), at 320 and 375 pt, default and the
// largest text: the Controls page of a scooter whose advertised Model ID conflicts with its serial (the Limited controls
// banner with Identify), and group S's unset charge limit ("Default (80%)", refused on a fresh status) on a Widgets
// Setting tiles row and Clean Home's four circles. The scooter is SimulatedScooter behind a transport that isn't the
// simulation (the simulation never refuses a sentinel and never shows the banner). Written only when RENDER_DIR is set
// (remote-test.sh --renders). This file builds on main too, so the same renders show the screens before the change.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
let followupTestKey = "860012345678"

/// A real (not simulated) link to a SimulatedScooter with a chosen serial; `prepare` adjusts each scooter it makes
/// (its status replies) before the link comes up. Identify's search finds the same scooter again after 300 ms.
final class FollowupTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    let serial: String
    var prepare: (SimulatedScooter) -> Void = { _ in }
    private(set) var advertisedPid: String?
    var advertisedMarker: Int { -1 }
    private(set) var identifies = 0
    private(set) var scooter: SimulatedScooter?
    private var searching = false

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?, serial: String) {
        self.scheduler = scheduler; self.candidate = candidate; self.serial = serial
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        searching = false
        events?.transportConnecting()
        connectSoon()
    }

    private func connectSoon() {
        scheduler.after(100) { [weak self] in
            guard let self, !self.searching else { return }
            let s = SimulatedScooter(owner: followupTestKey, style: .aes, serial: self.serial, scheduler: self.scheduler)
            self.prepare(s)
            self.scooter = s
            self.events?.transportReady()
        }
    }

    func identify() {
        identifies += 1
        scooter?.close()
        searching = true
        events?.transportSearching()
        scheduler.after(300) { [weak self] in
            guard let self, self.searching else { return }
            self.searching = false
            self.events?.transportConnecting()
            self.connectSoon()
        }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { searching = false; scooter?.close() }
}

/// One saved scooter behind a FollowupTransport, connected on a scripted clock.
@MainActor
final class FollowupRig {
    let suite = "volt-controls-followup-\(UUID().uuidString)"
    let settings: UserDefaults
    let clock = ManualScheduler()
    let model: AppModel
    let scooter: SavedScooter
    let transport: FollowupTransport

    /// Group S's 24431, its serial agreeing: the OEM charge limit with its unset 0 ("Default (80%)").
    static let groupS = (serial: "N2443000US0000001", pid: "24431")
    /// A 2538x advertisement on a 2547 serial: an identity conflict on the shared layer (Java's ModelRegistryTest).
    static let conflict = (serial: "Q2547ZZ9US7777777", pid: "25381")
    /// The OEM charge limit's status byte (0x6f sel 4's value in the 0x70 status, after its leading byte).
    static let chargeLimitByte = 31

    init(serial: String, pid: String, chargeLimit: UInt8? = nil) {
        settings = UserDefaults(suiteName: suite)!
        let clock = self.clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-followup-\(UUID().uuidString)"))
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09", advertisedPid: pid, serial: serial)
        model.store.put(scooter)
        try? model.keys.save(followupTestKey, for: scooter.id)
        transport = FollowupTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: scooter.peripheralID!), serial: serial)
        if let chargeLimit { transport.prepare = { $0.replies[.vehicle]?[Self.chargeLimitByte + 1] = chargeLimit } }
        model.makeTransport = { [unowned self] _, _ in self.transport }
        model.select(scooter.id)
    }

    func flushMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.rides.drain()
    }

    func connected() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        flushMain()
        clock.advance(2_000)
        flushMain()
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    /// Lets the scooter answer a few more polls (a fresh status) without the 7 s window running out.
    func settle() {
        clock.advance(2_000)
        flushMain()
    }

    func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
    }
}

final class ControlsFollowupRenderTests: XCTestCase {
    private static let tileIds = ["feature:charge_limit", "feature:headlight", "feature:auto_sensor", "feature:turn_sound"]

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let sizes: [(String, DynamicTypeSize)] = [("default", .large), ("largest", .accessibility5)]

        // The identity conflict's Controls page: the banner (and on the branch, its Identify).
        let conflict = FollowupRig(serial: FollowupRig.conflict.serial, pid: FollowupRig.conflict.pid)
        _ = try conflict.connected()
        for width in [CGFloat(320), 375] {
            for (tag, type) in sizes {
                let page = NavigationStack { AreaRegistry.shared.view(for: Route(HubPages.controls)) }
                    .environmentObject(conflict.model).environmentObject(Router())
                let image = render(page, settings: conflict.settings, size: CGSize(width: width, height: 700), type: type)
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("controls-conflict-banner-\(Int(width))-\(tag).png"))
            }
        }
        conflict.tearDown()

        // Group S's unset charge limit, freshly read: the Widgets tiles and Clean Home's circles.
        let rig = FollowupRig(serial: FollowupRig.groupS.serial, pid: FollowupRig.groupS.pid, chargeLimit: 0)
        let c = try rig.connected()
        rig.settle()
        for width in [CGFloat(320), 375] {
            for (tag, type) in sizes {
                rig.settle()
                let height = (64 * max(1, WidgetsGrid.textScale(type))).rounded() - WidgetsGrid.gap
                let tiles = SettingTilesWidget(ids: Self.tileIds, connection: c, actions: WidgetActions())
                    .frame(width: width - 32, height: height)
                    .padding(16)
                    .environmentObject(rig.model)
                let image = render(tiles, settings: rig.settings, size: CGSize(width: width, height: height + 32), type: type)
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("tiles-unset-charge-limit-\(Int(width))-\(tag).png"))

                let items: [CleanQuickItem] = Self.tileIds.compactMap { id in
                    QuickAccessActions.find(id).map { CleanHomeQuickLogic.item(id, $0, connection: c, recording: false) }
                }
                let circles = CleanQuickActions(items: items, tap: { _ in })
                    .frame(width: width - 32)
                    .padding(16)
                let shot = render(circles, settings: rig.settings, size: CGSize(width: width, height: 200), type: type)
                try XCTUnwrap(shot.pngData()).write(to: out.appendingPathComponent("clean-unset-charge-limit-\(Int(width))-\(tag).png"))
            }
        }
        rig.tearDown()
    }

    @MainActor
    private func render<V: View>(_ view: V, settings: UserDefaults, size: CGSize, type: DynamicTypeSize) -> UIImage {
        let root = view
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(VoltPalette.background)
            .defaultAppStorage(settings)
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.6)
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
