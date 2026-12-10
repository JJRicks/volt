// RD1b, Settings' behaviours and the leftovers (parity D20-D24, C06, C22-C24, and #1051 r1's P3s): the rules as
// decision tables, the hosted checks that can run in a window (the name preselected, the PIN keypad's action key, the
// title scrolling at the largest text with the keyboard up), and (only with RENDER_DIR) renders.

import Combine
import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

@MainActor
final class SettingsBehaviourTests: XCTestCase {
    private var suite: String!
    private var model: AppModel!

    override func setUp() {
        suite = "rd1b-tests-\(UUID().uuidString)"
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    // MARK: D20 My scooters' notice

    /// MoreScreen.refreshProfiles: the reason while a change is refused (whatever the list holds), else the empty line
    /// with no scooter, else nothing; Add a scooter at half strength only while refused.
    func testMyScootersNoticeTable() {
        let why = L.stopRecordingFirst
        XCTAssertEqual(ScootersView.notice(unavailable: why, empty: true), why)
        XCTAssertEqual(ScootersView.notice(unavailable: why, empty: false), why)
        XCTAssertEqual(ScootersView.notice(unavailable: nil, empty: true), L.emptyScooters)
        XCTAssertNil(ScootersView.notice(unavailable: nil, empty: false))
        XCTAssertEqual(ScootersView.addAlpha(unavailable: true), 0.5)
        XCTAssertEqual(ScootersView.addAlpha(unavailable: false), 1)
        XCTAssertEqual(ScootersView.noticeBelow, 12)
    }

    /// My scooters reads the "starting" reason through the model (it observes AppModel only): the ride library's open
    /// ending tells the model's observers, so the notice and the dimmed Add a scooter go as the library opens (#1061 r1 P3).
    func testTheLibraryOpeningRedrawsMyScooters() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rd1b-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let opened = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                              settings: UserDefaults(suiteName: suite)!, ridesRoot: root)
        defer { opened.connection?.close() }
        opened.rides.open()
        XCTAssertEqual(opened.scooterChangeUnavailable(), L.serviceStarting, "the library is opening")
        var toldWhenReady = false
        let watch = opened.objectWillChange.sink { _ in
            if opened.rides.storageReady && opened.scooterChangeUnavailable() == nil { toldWhenReady = true }
        }
        defer { watch.cancel() }
        let end = Date().addingTimeInterval(30)
        while !opened.rides.storageReady && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(opened.rides.storageReady)
        XCTAssertNil(opened.scooterChangeUnavailable())
        XCTAssertTrue(toldWhenReady, "the model's observers hear that the library is open")
    }

    // MARK: D21 Edit scooter's name

    func testTheNameIsSelectedOnlyAsTheSheetOpens() {
        XCTAssertTrue(EditScooter.selectsAll(first: true, fieldText: "Commuter", name: "Commuter"))
        XCTAssertFalse(EditScooter.selectsAll(first: false, fieldText: "Commuter", name: "Commuter"), "a later tap: the caret")
        XCTAssertFalse(EditScooter.selectsAll(first: true, fieldText: "Other field", name: "Commuter"), "another field")
        XCTAssertFalse(EditScooter.selectsAll(first: true, fieldText: "", name: ""), "nothing to select")
    }

    /// Hosted: Edit scooter opens with its field focused and the whole name selected, so typing replaces it.
    func testEditScooterOpensWithTheNameSelected() throws {
        model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01"))
        let id = try XCTUnwrap(model.store.scooters.first?.id)
        let sheet = EditScooterSheet(id: id, opened: "Commuter", release: false, find: false) { _ in }
        let window = host(sheet.environmentObject(model).environmentObject(Router()))
        defer { window.isHidden = true; window.rootViewController = nil }
        var field: UITextField?
        for _ in 0..<100 {
            field = Self.find(UITextField.self, in: window)
            if let f = field, f.isFirstResponder, let range = f.selectedTextRange, !range.isEmpty { break }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let f = try XCTUnwrap(field)
        XCTAssertTrue(f.isFirstResponder, "the field has focus")
        let range = try XCTUnwrap(f.selectedTextRange)
        XCTAssertEqual(f.offset(from: f.beginningOfDocument, to: range.start), 0)
        XCTAssertEqual(f.offset(from: range.start, to: range.end), "Commuter".utf16.count, "the whole name is selected")
    }

    // MARK: D23 the PIN keypad's action key

    func testThePinKeyIsNextThenSetPin() {
        XCTAssertEqual(SetPinKey.title(stepTwo: false), SecurityText.next)
        XCTAssertEqual(SetPinKey.title(stepTwo: true), SecurityText.pinSet)
        XCTAssertFalse(SetPinKey.enabled("123"))
        XCTAssertTrue(SetPinKey.enabled("1234"))
    }

    /// Hosted: the number pad gets a bar with the action key (PinKeyBar: UIKit's input accessory on the field), off
    /// until four digits are typed.
    func testThePinPadHasAnActionKey() throws {
        let c = model.startSimulation()
        let window = host(SetPinSheet(connection: c))
        defer { window.isHidden = true; window.rootViewController = nil }
        var field: UITextField?
        for _ in 0..<150 {
            field = Self.find(UITextField.self, in: window)
            if let f = field, f.isFirstResponder, f.inputAccessoryView != nil { break }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let f = try XCTUnwrap(field)
        XCTAssertEqual(f.keyboardType, .numberPad)
        XCTAssertTrue(f.isFirstResponder)
        let bar = try XCTUnwrap(f.inputAccessoryView as? UIToolbar, "the keypad's bar with Next")
        let key = try XCTUnwrap(bar.items?.last)
        XCTAssertEqual(key.title, SecurityText.next)
        XCTAssertEqual(key.accessibilityIdentifier, "pin-key-next")
        XCTAssertFalse(key.isEnabled, "off before four digits")
    }

    // MARK: D24 the connect step's problem line

    func testTheProblemLineIsBroughtIntoViewWhenItArrivesOrChanges() {
        XCTAssertTrue(SetupReveal.bringsIntoView(old: nil, new: "Timed out · retrying"), "arrives")
        XCTAssertTrue(SetupReveal.bringsIntoView(old: "Timed out · retrying", new: "Is it on?"), "changes")
        XCTAssertFalse(SetupReveal.bringsIntoView(old: "Is it on?", new: "Is it on?"), "the same line again")
        XCTAssertFalse(SetupReveal.bringsIntoView(old: "Is it on?", new: nil), "goes")
        XCTAssertFalse(SetupReveal.bringsIntoView(old: nil, new: ""), "empty")
    }

    // MARK: C22 Compare two rides

    func testCompareNeedsExactlyTwo() {
        XCTAssertFalse(CompareChoice.ready([]))
        XCTAssertFalse(CompareChoice.ready(["a"]))
        XCTAssertTrue(CompareChoice.ready(["a", "b"]))
    }

    // MARK: C24 the short-ride Undo bar

    func testTheUndoBarMovesAsAndroids() {
        XCTAssertEqual(ShortRideUndoMotion.enterMs, 260, "Motion.ENTER_MS")
        XCTAssertEqual(ShortRideUndoMotion.exitMs, 150, "Motion.EXIT_MS")
        XCTAssertEqual(ShortRideUndoMotion.standardCurve, [0.2, 0, 0, 1])
        XCTAssertEqual(ShortRideUndoMotion.fadeInCurve, [0, 0, 0.2, 1])
        XCTAssertEqual(ShortRideUndoMotion.fadeOutCurve, [0.4, 0, 1, 1])
        XCTAssertEqual(ShortRideUndoLayout.travel, 16)
    }

    // MARK: C06, C23, D22 in the sources

    func testSourcesCarryThePressTheKeyboardRuleAndTheCrossfade() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        func text(_ path: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8) }
        XCTAssertTrue(try text("Views/Home/JustBackView.swift").contains(".voltPressArea(shape: .rounded(JustBackBody.pressRadius)"))
        XCTAssertTrue(try text("Views/Rides/RecordingMomentView.swift").contains(".voltPressArea(shape: .rounded(JustBackBody.pressRadius))"))
        XCTAssertEqual(JustBackBody.pressRadius, 20)
        // The press look must leave a drag to Home's scroll (#1061 r1): onPressingChanged, not a LongPressGesture value,
        // which blocked the scroll under XCUITest (UITests/HomeMomentGestureTests).
        let press = try text("Views/VoltPressArea.swift").components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        XCTAssertTrue(press.contains(".onLongPressGesture(") && press.contains("onPressingChanged:"))
        XCTAssertFalse(press.replacingOccurrences(of: ".onLongPressGesture(", with: "").contains("LongPressGesture("),
                       "no LongPressGesture value in the card's gestures")
        XCTAssertEqual(VoltPress.rowAlpha, 26.0 / 255, "the cards' ripple is the row's accent at 26/255")
        let search = try text("Views/Search/HubSearchScreen.swift")
        XCTAssertTrue(search.contains(".simultaneousGesture(TapGesture().onEnded { if focused { focused = false } })"))
        let data = try text("Views/Data/DataPage.swift")
        XCTAssertTrue(data.contains(".id(choices.section)") && data.contains(".voltReveals(choices.section)"))
    }

    // MARK: #1051 r1 P3a: the back link's ladder

    func testTheBackLinkLadder() {
        let battery = PageHeader.rungs(HubPages.battery)
        XCTAssertEqual(battery.first, PageHeader.title(HubPages.battery))
        XCTAssertEqual(battery.last, "", "the arrow alone last")
        if let short = HubPages.shortTitle(HubPages.battery), short != PageHeader.title(HubPages.battery) {
            XCTAssertEqual(battery, [PageHeader.title(HubPages.battery), short, ""], "a subject's short name in between")
        }
        XCTAssertEqual(PageHeader.rungs(HubPages.settings), [PageHeader.title(HubPages.settings), ""], "no short name: full, then the arrow")
    }

    /// Drawn 90 pt wide at the largest text: the link is the arrow alone (no cut name), so nothing is drawn past the
    /// arrow (18 pt in, 16 wide); with room, the words follow it.
    func testANarrowBackLinkIsTheArrowAlone() throws {
        func inkPast(_ x: CGFloat, width: CGFloat) throws -> Bool {
            let router = Router()
            router.path = [.settings, .about]
            let link = PageBackLink(route: .about).environmentObject(router)
                .environment(\.dynamicTypeSize, .accessibility5)
                .frame(width: width)
                .background(Color.white)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: link)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            let w = image.width, h = image.height
            let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            for y in 0..<h { for px in Int(x)..<w where bytes[y * ctx.bytesPerRow + px * 4 + 1] < 160 { return true } }
            return false
        }
        XCTAssertFalse(try inkPast(40, width: 90), "the arrow alone")
        XCTAssertTrue(try inkPast(40, width: 400), "the name beside the arrow with room")
    }

    // MARK: #1051 r1 P3b: the title at the largest text with the keyboard up

    func testTheTitleScrollsOnlyAtTheLargestTextWithTheKeyboardUp() {
        XCTAssertFalse(VoltPageHeader.scrolls(accessibilityText: false, keyboardUp: false))
        XCTAssertFalse(VoltPageHeader.scrolls(accessibilityText: false, keyboardUp: true))
        XCTAssertFalse(VoltPageHeader.scrolls(accessibilityText: true, keyboardUp: false))
        XCTAssertTrue(VoltPageHeader.scrolls(accessibilityText: true, keyboardUp: true))
    }

    private final class Frames { var header: CGRect = .zero }

    /// Hosted: at AX5, the keyboard's arrival moves the title into the scroll (it scrolls away with the page); its
    /// departure pins it again. At the default size the keyboard changes nothing.
    func testTheTitleJoinsTheScrollWithTheKeyboardAtTheLargestText() throws {
        try XCTSkipIf(UIApplication.shared.applicationState == .background, "Volt is in the background (#1049)")
        for (type, scrolls) in [(DynamicTypeSize.accessibility5, true), (.large, false)] {
            let frames = Frames()
            let page = VoltPage(title: "Owner key") {
                ForEach(0..<40, id: \.self) { i in Text("Row \(i)").frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }
            }
            .onPreferenceChange(PageHeaderFrameKey.self) { frames.header = $0 }
            .environment(\.dynamicTypeSize, type)
            let window = host(page, width: 375)
            defer { window.isHidden = true; window.rootViewController = nil }
            NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
            settle(0.3)
            let scroll = try XCTUnwrap(Self.all(UIScrollView.self, in: window).first { $0.contentSize.height > $0.bounds.height })
            let before = frames.header
            XCTAssertGreaterThan(before.height, 10, "\(type): the title is drawn")
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentOffset.y + 200), animated: false)
            settle(0.3)
            if scrolls {
                XCTAssertEqual(frames.header.minY, before.minY - 200, accuracy: 2, "\(type): the title scrolled with the page")
            } else {
                XCTAssertEqual(frames.header.minY, before.minY, accuracy: 0.5, "\(type): the title stayed fixed")
            }
            NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
            settle(0.3)
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentOffset.y + 100), animated: false)
            let pinned = frames.header.minY
            settle(0.3)
            XCTAssertEqual(frames.header.minY, pinned, accuracy: 0.5, "\(type): the keyboard gone, the title is fixed again")
        }
    }

    // MARK: helpers

    private func host<V: View>(_ view: V, width: CGFloat = 375) -> UIWindow {
        let window = PageHeaderRenderTests.sceneWindow(width: width, height: 700)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        settle(0.4)
        return window
    }

    private func settle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? { all(type, in: view).first }

    static func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        var found: [T] = []
        func walk(_ v: UIView) {
            if let t = v as? T { found.append(t) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found
    }
}

/// Renders (RENDER_DIR): rd1b-<page>-<width>-<scheme>-<text>.png, routed (the back link and the fixed header) on a fresh
/// model: My scooters with none saved (the caption notice, D20), and three child pages whose back links name Settings,
/// Battery & charging and Service (the ladder, #1051 r1 P3a), at 320, 375 and 440 pt, dark and light, default and
/// largest text.
@MainActor
final class SettingsBehaviourRenderTests: XCTestCase {
    private var suite: String!
    private var model: AppModel!

    override func setUp() {
        suite = "rd1b-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private struct Stack: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear.navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
        }
    }

    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let pages: [(String, [Route])] = [("scooters-empty", [.settings, .scooters]), ("back-about", [.settings, .about]),
                                          ("back-battery-history", [.battery, .batteryHistory]), ("back-maintenance", [.service, .maintenance])]
        for (name, path) in pages {
            for width: CGFloat in [320, 375, 440] {
                for (tag, type) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                    for scheme in [UIUserInterfaceStyle.dark, .light] {
                        let router = Router()
                        router.path = path
                        let host = UIHostingController(rootView: Stack(router: router).environment(\.dynamicTypeSize, type)
                            .environmentObject(model!).environmentObject(model.bluetooth).environmentObject(router))
                        host.overrideUserInterfaceStyle = scheme
                        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
                        let window = PageHeaderRenderTests.sceneWindow(width: width, height: 700)
                        window.overrideUserInterfaceStyle = scheme
                        window.rootViewController = host
                        window.makeKeyAndVisible()
                        let end = Date().addingTimeInterval(0.7)
                        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 2
                        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                        }
                        let file = "rd1b-\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag).png"
                        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                        window.isHidden = true
                        window.rootViewController = nil
                    }
                }
            }
        }
    }
}
