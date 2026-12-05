// Clean Home and the page tree on the simulated scooter (a US UT5 MAX) with a ManualScheduler: the registry's pages
// against HubPages, every control on exactly one registered page, the subjects' summaries following the link, the
// quick actions through the gate, and each scooter's own four (home_quick_v1_<profile id>).
import XCTest
import VoltKit
@testable import Volt

final class HomeTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!

    override func setUp() {
        suite = "volt-home-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                 ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true))
    }

    private func simulation() -> (ScooterConnection, ManualScheduler) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, clock)
    }

    /// Every registered page is a page of the tree (or an iPhone page under one), and Back from it reaches Home through
    /// pages the iPhone has.
    func testEveryPageIsReachableFromHome() {
        let registry = AreaRegistry.shared
        for page in HubPages.all where page != HubPages.home && registry.hasPage(page) {
            for step in HubPages.path(page).dropFirst() { XCTAssertTrue(registry.hasPage(step), page + " passes through " + step) }
        }
        for subject in HubPages.subjects where registry.subjects[subject] != nil {
            XCTAssertTrue(registry.hasPage(registry.subjects[subject]!.route.page), subject)
        }
        for page in [HubPages.controls, HubPages.controlsAssists, HubPages.controlsLimits, HubPages.lights, HubPages.lightsLine,
                     HubPages.lightsStar, HubPages.security, HubPages.service, HubPages.serviceMaintenance, HubPages.ride, HubPages.data,
                     HubPages.settings] {
            XCTAssertTrue(registry.hasPage(page), page)
        }
    }

    /// Walks the tree: each control of the catalogue sits on exactly one page (ControlsPages), and that page is one the
    /// iPhone opens; the simulation's every row is shown on its section's page.
    func testEveryControlAppearsExactlyOnce() {
        let registry = AreaRegistry.shared
        var placed: [String: String] = [:]
        for spec in ControlsPages.specs {
            for id in spec.rows where !ControlsPages.isLink(id) {
                XCTAssertNil(placed[id], id + " on two pages")
                placed[id] = spec.page
            }
        }
        for f in ScooterCommands.catalog() where !ControlsPages.never.contains(f.key) {
            guard let page = placed[f.key] else { XCTFail(f.key + " on no page"); continue }
            XCTAssertTrue(registry.hasPage(page) || page == HubPages.battery || page == HubPages.batteryModes,
                          f.key + " on " + page + ", which the iPhone doesn't open")
        }
        let (c, _) = simulation()
        var seen = Set<String>()
        for section in c.controls.sections {
            XCTAssertTrue(registry.hasPage(section.page) || section.page.hasPrefix(HubPages.battery), section.page)
            for row in section.rows { XCTAssertTrue(seen.insert(row.key).inserted, row.key + " twice") }
        }
    }

    func testSummariesFollowTheLink() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertNotNil(model.lightsSummary(), "the simulated UT5 MAX reports its lights")
        XCTAssertNotNil(model.batterySummary())
        XCTAssertNil(model.securitySummary(), "PIN and proximity aren't read on the iPhone: no guess")
        XCTAssertEqual(AreaRegistry.shared.subjects[HubPages.data]?.summary(model), HubSummaryText.data)
        c.close()
        clock.advance(1_000)
        XCTAssertNil(model.batterySummary(), "no live charging state: no battery summary")
        XCTAssertNil(model.controlsSummary(), "no live drive mode: no controls summary")
    }

    func testDirectToggleGoesThroughTheGateOnce() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        // The first control this model shows as a plain switch that is a quick action's direct toggle.
        let key = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { r in
            r.kind == .toggle && HomeQuickActions.entry("feature:" + r.key)?.directToggle == true
        }?.key)
        let before = try XCTUnwrap(CleanHomeQuickLogic.row(c, key)?.current)
        var opened: [String] = []
        CleanHomeQuickLogic.perform("feature:" + key, connection: c, rides: model.rides) { opened.append($0) }
        XCTAssertTrue(CleanHomeQuickLogic.row(c, key)?.pending == true)
        let entry = try XCTUnwrap(HomeQuickActions.entry("feature:" + key))
        XCTAssertEqual(CleanHomeQuickLogic.item("feature:" + key, entry, connection: c, recording: false).state?.look,
                       before == 0 ? .off : .on, "the circle follows the readback, not the tap")
        // A second tap while the change is in flight is the same operation.
        CleanHomeQuickLogic.perform("feature:" + key, connection: c, rides: model.rides) { opened.append($0) }
        clock.advance(3_000)
        XCTAssertNotEqual(CleanHomeQuickLogic.row(c, key)?.current, before)
        XCTAssertEqual(CleanHomeQuickLogic.item("feature:" + key, entry, connection: c, recording: false).state?.look,
                       before == 0 ? .on : .off)
        XCTAssertTrue(opened.isEmpty)
        // A control that isn't a direct toggle opens its page; a page id opens its page.
        CleanHomeQuickLogic.perform("feature:maximum_speed", connection: c, rides: model.rides) { opened.append($0) }
        CleanHomeQuickLogic.perform("section:Security", connection: c, rides: model.rides) { opened.append($0) }
        XCTAssertEqual(opened, [HubPages.controls, HubPages.security])
    }

    /// F11: Home's direct toggle asks the official app's caution first, as the Controls page does (Android's
    /// confirmChange): traction control on an OEM-mapped model asks before turning off; a toggle with no caution sends.
    func testDirectToggleAsksItsCautionFirst() throws {
        // An OEM-mapped model whose traction control has the official app's caution for Off.
        let pids = ["24182", "25462", "24162", "23452", "25382", "22131", "26142"]
        let decision = try XCTUnwrap(pids.lazy.map { pid in
            CapabilityResolver.decide("traction_control", DeviceDescriptor.of(serial: nil, advertisedPid: pid, advertisedWallMs: 1), nil, nil)
        }.first { ModelRegistry.caution($0, 0) != nil }, "an OEM-mapped model with traction control's caution")
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let id = "feature:traction_control"
        XCTAssertEqual(HomeQuickActions.entry(id)?.directToggle, true)
        let row = try XCTUnwrap(CleanHomeQuickLogic.row(c, "traction_control"))
        if row.current == 0 {
            c.change("traction_control", to: 1)
            clock.advance(3_000)
        }
        XCTAssertEqual(CleanHomeQuickLogic.row(c, "traction_control")?.current, 1)
        var asked: [CleanHomeQuickLogic.Ask] = []
        let oem: (String, Int) -> String? = { key, value in key == "traction_control" ? ModelRegistry.caution(decision, value) : nil }
        CleanHomeQuickLogic.perform(id, connection: c, rides: model.rides, open: { _ in }, ask: { asked.append($0) }, caution: oem)
        XCTAssertEqual(asked.map(\.value), [0], "turning traction control off asks first")
        XCTAssertEqual(asked.first?.caution, ModelRegistry.caution(decision, 0))
        // #sheets G02: the same titled alert as Controls' (MainActivity.confirmChange: the control's name over the caution).
        XCTAssertEqual(asked.first?.label, row.label, "titled with the control's name")
        XCTAssertNotEqual(CleanHomeQuickLogic.row(c, "traction_control")?.pending, true, "nothing sent before Continue")
        clock.advance(3_000)
        XCTAssertEqual(CleanHomeQuickLogic.row(c, "traction_control")?.current, 1)
        // No caution: the change goes at once.
        CleanHomeQuickLogic.perform(id, connection: c, rides: model.rides, open: { _ in }, ask: { asked.append($0) }, caution: { _, _ in nil })
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(CleanHomeQuickLogic.row(c, "traction_control")?.pending, true)
        clock.advance(3_000)
        XCTAssertEqual(CleanHomeQuickLogic.row(c, "traction_control")?.current, 0)
    }

    /// F03: the Battery summary never says "Limit 0%" for the OEM charge limit's 0 (HubSummaries.known, as
    /// HubSubjects.chargeLimit reads it): the oemChargeLimit variant doesn't define 0.
    func testOemChargeLimitZeroIsUnknown() {
        let pids = ["24182", "25462", "24162", "23452", "22131", "26142", "24192", "25172"]
        let variants = pids.compactMap { pid in
            CapabilityResolver.decide("charge_limit", DeviceDescriptor.of(serial: nil, advertisedPid: pid, advertisedWallMs: 1), nil, nil).variant
        }
        guard let variant = variants.first(where: { $0.id == "charge_limit.oem" }) else { return XCTFail("an OEM charge limit") }
        XCTAssertNil(HubSummaries.known(variant, 0), "the OEM limit's sentinel 0 is unknown")
        XCTAssertEqual(HubSummaries.known(variant, 80), 80)
        // HubSubjects: with the limit offered but unknown, the Battery row has no summary line (never "Limit 0%").
        XCTAssertNil(HubSummaries.battery(limitOffered: true, limit: HubSummaries.known(variant, 0), level: 76, charging: true))
        XCTAssertEqual(HubSummaries.battery(limitOffered: true, limit: HubSummaries.known(variant, 80), level: 76, charging: true)?.percent, 80)
    }

    func testNothingIsSentWithoutALink() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let key = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { r in
            r.kind == .toggle && HomeQuickActions.entry("feature:" + r.key)?.directToggle == true
        }?.key)
        let before = CleanHomeQuickLogic.row(c, key)?.current
        c.close()
        clock.advance(1_000)
        CleanHomeQuickLogic.perform("feature:" + key, connection: c, rides: model.rides) { _ in }
        clock.advance(2_000)
        XCTAssertNotEqual(CleanHomeQuickLogic.row(c, key)?.pending, true, "no change goes out without the link")
        XCTAssertEqual(CleanHomeQuickLogic.row(c, key)?.current, before)
    }

    func testEachScooterKeepsItsOwnFour() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        let b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "23452")
        model.store.put(a); model.store.put(b)
        model.select(a.id)
        let defaultsA = model.homeQuickIDs()
        XCTAssertEqual(defaultsA, HomeQuickActions.defaults(for: model.homeDescriptor))
        XCTAssertNil(settings.string(forKey: HomeQuickActions.key(a.id.uuidString)), "defaults are never written")
        model.saveHomeQuick(["lights", "riding", "record", "rides"])
        XCTAssertEqual(settings.string(forKey: HomeQuickActions.key(a.id.uuidString)), "lights,riding,record,rides")
        model.select(b.id)
        XCTAssertNotEqual(model.homeQuickIDs(), ["lights", "riding", "record", "rides"])
        model.saveHomeQuick(["stats", "rides", "riding", "record"])
        model.select(a.id)
        XCTAssertEqual(model.homeQuickIDs(), ["lights", "riding", "record", "rides"])
        // A relaunch reads the same four from the same settings.
        let again = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock })
        again.store.put(a); again.select(a.id)
        XCTAssertEqual(again.homeQuickIDs(), ["lights", "riding", "record", "rides"])
    }

    func testAnAndroidIDTheIPhoneLacksIsKeptStored() {
        let model = makeModel(ManualScheduler())
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(a); model.select(a.id)
        let stored = "charge_alerts,more:Lab,controls,feature:pin"
        settings.set(stored, forKey: HomeQuickActions.key(a.id.uuidString))
        _ = model.homeQuickIDs()
        XCTAssertEqual(settings.string(forKey: HomeQuickActions.key(a.id.uuidString)), stored, "never rewritten for an iPhone gap")
    }

    func testSimulationNeverWritesAScootersFour() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(a); model.select(a.id)
        model.startSimulation()
        clock.advance(4_000)
        model.saveHomeQuick(["stats", "rides", "riding", "record"])
        XCTAssertEqual(model.homeQuickIDs(), ["stats", "rides", "riding", "record"])
        XCTAssertNil(settings.string(forKey: HomeQuickActions.key(a.id.uuidString)))
    }

    /// -VoltOpen: each page of the tree the iPhone has opens through the same stack a tap builds; Home, a hidden page and
    /// an unknown id open nothing; a render or a sweep launch ignores it.
    func testVoltOpenOpensEveryPageTheIPhoneHas() {
        let registry = AreaRegistry.shared
        for page in HubPages.all where page != HubPages.home {
            let stack = registry.stack(to: page)
            if registry.hasPage(page) {
                XCTAssertEqual(stack?.last, Route(page), page)
                XCTAssertEqual(stack?.map(\.page), HubPages.path(page).dropFirst().filter { registry.hasPage($0) }, page)
            } else {
                XCTAssertNil(stack, page + " is hidden: Home")
            }
        }
        XCTAssertNil(registry.stack(to: HubPages.home)); XCTAssertNil(registry.stack(to: "bogus"))
        XCTAssertEqual(AreaRegistry.openOnLaunch(["Volt", "-VoltOpen", "battery"]), "battery")
        XCTAssertNil(AreaRegistry.openOnLaunch(["Volt", "-VoltOpen", "battery", "-voltRender", "dashboard"]))
        XCTAssertNil(AreaRegistry.openOnLaunch(["Volt", "-VoltOpen", "battery", "-VoltHardwareSweep", "list"]))
        XCTAssertNil(AreaRegistry.openOnLaunch(["Volt", "-VoltOpen"]))
    }
}
