// RX1: Volt's sheet and Volt's selector where the iPhone drew iOS's own (parity sweep Dec 9: C01, C04, C21, D4, D12-D15).
// The rules: the sheets (Battery alerts, Live charging, Charger, Map settings, Export ride data, the maintenance sheets,
// Text size) have Volt's frame and no navigation bar, the explanation line and the glide at Android's sizes; the selector
// (Units, Telemetry refresh, Live charging's two, Charger, Appearance, Map settings' Online map) has Android's sizes and
// slide, wraps rather than cuts, and reads in VoiceOver as the picker it stands for. Renders of every sheet and selector
// at 320 and 375 pt, dark and light, default and largest text, are written only when RENDER_DIR is set
// (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class VoltSheetsSelectorsTests: XCTestCase {
    private var suite = ""
    private var model: AppModel!
    /// Export's rides, in a folder of their own (RideExportTests' setup), removed after each test.
    private var rideRoot: URL?
    private var exportRides: RideController?

    override func setUp() {
        super.setUp()
        suite = "volt-rx1-\(UUID().uuidString)"
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!)
        // A saved scooter, so the maintenance sheets have a book to show (RenderSetup's savedScooters scenes).
        model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: "25382", serial: "N2538000US0000001"))
    }

    override func tearDown() {
        if let rideRoot { try? FileManager.default.removeItem(at: rideRoot) }
        exportRides = nil
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        model = nil
        super.tearDown()
    }

    // MARK: The rules

    /// SegmentedSelector's numbers (SegmentedSelector.java:132-160, 228-259) and sheetContent's (MainActivity.java:5388).
    func testAndroidsSizesAndMotion() {
        XCTAssertEqual(VoltSegmentedChoices.slideSeconds, 0.19, "the pill slides in 190 ms")
        XCTAssertEqual(VoltSegmentedChoices.corner, 14)
        XCTAssertEqual(VoltSegmentedChoices.inset, 4)
        XCTAssertEqual(VoltSegmentedChoices.choiceMin, 48)
        XCTAssertEqual(VoltType.segmentChoice, VoltTypeSpec(.bold, 13, .subheadline), "13 sp bold")
        XCTAssertEqual(VoltSheetFit.glideSeconds, 0.22, "Motion.sheet glides in CHANGE_MS")
        XCTAssertEqual(VoltSheetFit.noteBelow, 14)
        XCTAssertEqual(VoltType.sheetTitle.size, 20, "sheetContent's title")
        XCTAssertEqual(VoltType.sheetTitleLarge.size, 22, "Rides' sheetHeader and Map settings' title")
        XCTAssertEqual(VoltType.sheetNote, VoltTypeSpec(.regular, 13, .subheadline), "the explanation line")
        // Reduce Motion: neither the slide nor the glide runs (Ui.motionEnabled).
        XCTAssertNil(VoltMotion.animation(VoltSegmentedChoices.slide, reduce: true))
        XCTAssertNil(VoltMotion.animation(VoltSheetFit.glide, reduce: true))
        XCTAssertNotNil(VoltMotion.animation(VoltSheetFit.glide, reduce: false))
    }

    private func selectorSize(_ labels: [String], width: CGFloat, _ type: DynamicTypeSize) -> CGSize {
        VoltTextScale.contentSize = UIContentSizeCategory(type)
        let host = UIHostingController(rootView: VoltSegmentedChoices(title: "Units", labels: labels, selected: 0) { _ in }
            .environment(\.dynamicTypeSize, type))
        return host.sizeThatFits(in: CGSize(width: width, height: 2_000))
    }

    /// One row of 48 pt choices in a 4 pt track at the default size; at the largest text the choices wrap into rows
    /// (setWrapChoices) inside the width instead of running off it.
    func testSelectorHeightAndWrap() {
        defer { VoltTextScale.contentSize = .large }
        let units = UnitPreferences.unitsOptions.map(\.label)
        let one = selectorSize(units, width: 339, .large)
        let row: CGFloat = VoltSegmentedChoices.choiceMin + 2 * VoltSegmentedChoices.inset
        XCTAssertEqual(one.height, row, accuracy: 0.5, "one row of 48 pt choices: \(one)")
        let big = selectorSize(units, width: 284, .accessibility5)
        XCTAssertGreaterThan(big.height, row * 2, "the choices wrap into rows at AX5: \(big)")
        XCTAssertLessThanOrEqual(big.width, 284.5, "never wider than the room")
    }

    // MARK: VoiceOver

    /// SwiftUI builds its accessibility elements only while an assistive technology is on: the test process turns
    /// libAccessibility's application switch on for `body` (as accessibility snapshot tools do), then back as it was.
    private func withAccessibility<T>(_ body: () throws -> T) rethrows -> T {
        typealias Set = @convention(c) (UInt8) -> Void
        typealias Get = @convention(c) () -> UInt8
        guard let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let setter = dlsym(lib, "_AXSApplicationAccessibilitySetEnabled"),
              let getter = dlsym(lib, "_AXSApplicationAccessibilityEnabled") else { return try body() }
        let set = unsafeBitCast(setter, to: Set.self)
        let was: UInt8 = unsafeBitCast(getter, to: Get.self)()
        set(1)
        defer { set(was) }
        return try body()
    }

    /// Every accessibility element under `root`, depth first.
    private func elements(_ root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 60 else { return [] }
        var out: [NSObject] = [root]
        if let list = root.accessibilityElements as? [NSObject] {
            for e in list where e !== root { out += elements(e, depth: depth + 1) }
        } else if let view = root as? UIView {
            for s in view.subviews { out += elements(s, depth: depth + 1) }
        }
        return out
    }

    private func spoken(_ view: some View) -> [(label: String, traits: UIAccessibilityTraits)] {
        withAccessibility { read(view) }
    }

    private func read(_ view: some View) -> [(label: String, traits: UIAccessibilityTraits)] {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 300))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { window.isHidden = true; window.rootViewController = nil }
        return elements(host.view).compactMap { e in
            guard e.isAccessibilityElement, let label = e.accessibilityLabel, !label.isEmpty else { return nil }
            return (label, e.accessibilityTraits)
        }
    }

    /// The settings' selectors read as the picker they stand for: each choice by its own name, the chosen one selected,
    /// and a pick from VoiceOver goes through `choose` as a tap does.
    func testTheSelectorReadsAsAPicker() {
        var picks: [Int] = []
        let labels = UnitPreferences.unitsOptions.map(\.label)
        let read = spoken(VoltSegmentedChoices(title: L.unitsDistance, labels: labels, selected: 1) { picks.append($0) })
        let selected = read.filter { $0.traits.contains(.selected) }
        XCTAssertEqual(selected.map(\.label), [labels[1]], "only the chosen choice is selected: \(read)")
        for label in labels { XCTAssertTrue(read.contains { $0.label == label }, "\(label) is read: \(read)") }
        XCTAssertFalse(read.contains { $0.label.contains(":") }, "not the scooter rows' 'Title: choice' buttons: \(read)")
    }

    /// The scooter's rows keep their buttons ("Pattern: Breathing" with the remembered value), so a refused row's chosen
    /// choice still says why.
    func testScooterRowsKeepTheirChoiceButtons() {
        let read = spoken(VoltSegmentedChoices(title: "Pattern", labels: ["Steady", "Breathing"], selected: 1,
                                               values: ["", "last known"], voiceOver: .choices) { _ in })
        let breathing = TextCatalog.string("ui_selector_choice", "Pattern", "Breathing")
        XCTAssertTrue(read.contains { $0.label == breathing && $0.traits.contains(.selected) && $0.traits.contains(.button) },
                      "\(read)")
    }

    // MARK: The sheets' frame

    /// A navigation bar anywhere under `view`: iOS's own sheet frame (centred title, Done in the bar).
    private func hasNavigationBar(_ view: UIView) -> Bool {
        view is UINavigationBar || view.subviews.contains { hasNavigationBar($0) }
    }

    private func hosted(_ view: some View, check: (UIView) -> Void) {
        let host = UIHostingController(rootView: view.environmentObject(model).environmentObject(Router()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(host.view)
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Each sheet is Volt's: no navigation bar (no centred title, no Done or Cancel in a bar), its title as a heading,
    /// and the round close on Android's sheets, Cancel/Apply or Done at the foot of Android's dialogs.
    func testTheSheetsAreVoltsSheets() throws {
        MaintenanceRenderSeed.seed(model)
        let ride = try XCTUnwrap(exportRide(), "the synthetic ride exports")
        let sheets: [(String, AnyView, Bool)] = sheetsUnderTest(ride).map { ($0.name, $0.view, $0.roundClose) }
        for (name, view, roundClose) in sheets {
            withAccessibility { hosted(view) { root in
                XCTAssertFalse(hasNavigationBar(root), "\(name): no navigation bar")
                let read = elements(root)
                let close = read.contains { $0.accessibilityLabel == L.close && $0.accessibilityTraits.contains(.button) }
                XCTAssertEqual(close, roundClose, "\(name): the round close \(roundClose ? "" : "not ")shown")
                XCTAssertTrue(read.contains { $0.accessibilityTraits.contains(.header) }, "\(name): the title is a heading")
            } }
        }
    }

    private struct SheetCase {
        let name: String
        let view: AnyView
        let roundClose: Bool
    }

    private func sheetsUnderTest(_ ride: RideController.ExportRide?) -> [SheetCase] {
        let clock = ManualScheduler(startMs: 0)
        let sim = ScooterConnection(scooterID: nil, title: "Simulated", transport: SimulatedTransport(scheduler: clock, charge: .init()),
                                    scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        var out: [SheetCase] = [
            SheetCase(name: "battery-alerts", view: AnyView(ChargeAlertSheet(hub: model.chargeAlerts, notices: model.notices)), roundClose: true),
            SheetCase(name: "live-charging", view: AnyView(ChargeLiveSheet(hub: model.chargeLive).voltPageRows()), roundClose: true),
            SheetCase(name: "charger", view: AnyView(ChargerSheet(connection: sim)), roundClose: true),
            SheetCase(name: "map-settings", view: AnyView(MapSettingsSheet(defaults: UserDefaults(suiteName: suite)!)), roundClose: false),
            SheetCase(name: "maintenance-detail", view: AnyView(MaintenanceSheetView(which: .detail("brakes"))), roundClose: true),
            SheetCase(name: "maintenance-snooze", view: AnyView(MaintenanceSheetView(which: .snooze("brakes"))), roundClose: true),
            SheetCase(name: "maintenance-delete", view: AnyView(MaintenanceSheetView(which: .delete("brakes"))), roundClose: true),
            SheetCase(name: "text-size", view: AnyView(TextSizeSheet(stored: 1)), roundClose: false),
        ]
        if let ride, let rides = exportRides {
            out.append(SheetCase(name: "export", view: AnyView(RideExportSheet(ride: ride, rides: rides)), roundClose: true))
        }
        return out
    }

    /// One finished synthetic ride in a ride library of its own (RideExportTests.seed), ready for Export ride data.
    private func exportRide() throws -> RideController.ExportRide? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-rx1-\(UUID().uuidString)", isDirectory: true)
        rideRoot = root
        let rides = RideController(root: root, settings: UserDefaults(suiteName: suite)!, clock: ManualScheduler())
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
        exportRides = rides
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let wall: Int64 = 1_791_806_400_000
        let id = try library.start(scooterId: "UT5", label: "Ride", wallMs: wall, monoMs: 0)
        for s in 0..<30 {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + 30_000, monoMs: 30_000)
        rides.open()
        spin { rides.rides.count == 1 }
        var got: RideController.ExportRide?, done = false
        rides.exportRide(id, zone: TimeZone(identifier: "America/Denver")!) { got = $0; done = true }
        spin { done }
        return got
    }

    private func spin(_ until: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    // MARK: Renders (RENDER_DIR)

    /// Each sheet presented over a plain page as the iPhone shows it (the system sheet holding Volt's frame), and the
    /// Units page and Telemetry refresh's sheet with Volt's selector: 320 and 375 pt, dark and light, default and largest.
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        MaintenanceRenderSeed.seed(model)
        let ride = try exportRide()
        var scenes: [(String, AnyView, Bool)] = sheetsUnderTest(ride).map { ($0.name, $0.view, true) }
        scenes.append(("telemetry-refresh", AnyView(TelemetryRefreshSheet()), true))
        scenes.append(("appearance", AnyView(AppearanceSheet()), true))
        scenes.append(("units-page", AnyView(NavigationStack { UnitsSettingsView() }), false))
        let saved = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(saved); VoltTextScale.contentSize = .large }
        for (name, view, sheet) in scenes {
            for (size, width, type) in TestRenderPNG.sizes {
                for scheme in [ColorScheme.dark, .light] {
                    let url = URL(fileURLWithPath: dir)
                        .appendingPathComponent("rx1-\(name)-\(size)-\(scheme == .dark ? "dark" : "light").png")
                    try render(view, sheet: sheet, width: width, type: type, scheme: scheme, to: url)
                }
            }
        }
    }

    private func render(_ view: AnyView, sheet: Bool, width: CGFloat, type: DynamicTypeSize, scheme: ColorScheme, to url: URL) throws {
        VoltTextScale.contentSize = UIContentSizeCategory(type)
        let model: AppModel = self.model
        let page: AnyView = sheet
            ? AnyView(VoltPalette.background.ignoresSafeArea().sheet(isPresented: .constant(true)) {
                view.environmentObject(model).environmentObject(Router()).environment(\.dynamicTypeSize, type)
                    .preferredColorScheme(scheme)
            })
            : view
        let host = UIHostingController(rootView: page.environmentObject(model).environmentObject(Router())
            .environment(\.dynamicTypeSize, type))
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        let category: UIContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.preferredContentSizeCategory = category
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 667))
        window.overrideUserInterfaceStyle = style
        window.traitOverrides.preferredContentSizeCategory = category
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(1.0)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        if sheet { XCTAssertNotNil(host.presentedViewController, "\(url.lastPathComponent): the sheet is up") }
        // The window's own layers, back to front: the page, then the sheet's container (dimming and sheet) over it.
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            for layer in window.subviews { layer.drawHierarchy(in: layer.frame, afterScreenUpdates: true) }
        }
        host.presentedViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        try XCTUnwrap(image.pngData()).write(to: url)
    }
}
