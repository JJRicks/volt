// The owner page's shots of the home-screen widgets as SpringBoard draws them (not mock-ups): Volt writes a fixture
// snapshot (-voltWidgetFixture), then this adds each widget to the home screen through SpringBoard's own Edit › Add
// Widget sheet and takes the screen. Run by tools/widget-shots.sh, one simulator per width, appearance and text size
// (set from outside with simctl); the PNGs go to WIDGET_SHOTS_DIR (TEST_RUNNER_WIDGET_SHOTS_DIR). Not part of VoltTests:
// it drives SpringBoard and takes minutes. Each step's SpringBoard tree is written beside the shots when a step fails.

import XCTest

final class WidgetShotsTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var out: URL { URL(fileURLWithPath: env["WIDGET_SHOTS_DIR"] ?? NSTemporaryDirectory(), isDirectory: true) }
    private var tag: String { env["WIDGET_SHOTS_TAG"] ?? "shot" }
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    /// One screen per fixture: Battery overview (small), Lock bar (small) and Charging (medium) on one home page.
    func testHomeScreenWidgets() throws {
        let fixture = env["WIDGET_FIXTURE"] ?? "charging"
        let app = XCUIApplication()
        app.launchArguments = ["-voltWidgetFixture", fixture]
        app.launch()
        sleep(7) // the simulation reaches its readings and the fixture is written
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // The matching in-app view: Volt's Home with the same simulated scooter, beside the widgets on the owner page.
        shoot("\(tag)-\(fixture)-app")
        XCUIDevice.shared.press(.home)
        sleep(2)
        if env["WIDGET_SHOTS_ADD"] != "0" {
            // Gallery order: Volt's widgets as the bundle lists them after the Live Activity: Battery overview, Charging,
            // Lock bar; each kind's sizes in its families' order.
            try add(kindIndex: 0, sizeIndex: 0) // Battery overview, small
            try add(kindIndex: 2, sizeIndex: 0) // Lock bar, small
            try add(kindIndex: 1, sizeIndex: 0) // Charging, medium
        }
        sleep(3)
        shoot("\(tag)-\(fixture)")
    }

    /// The home screen's icon and widget look (iOS 18+: Edit › Customize › Tinted or Clear), then the same screen.
    /// Run after testHomeScreenWidgets on the same simulator (WIDGET_SHOTS_ADD=0), WIDGET_SHOTS_STYLE=Tinted|Clear|Default.
    func testHomeScreenStyle() throws {
        let style = env["WIDGET_SHOTS_STYLE"] ?? "Tinted"
        let fixture = env["WIDGET_FIXTURE"] ?? "charging"
        let app = XCUIApplication()
        app.launchArguments = ["-voltWidgetFixture", fixture]
        app.launch()
        sleep(7)
        XCUIDevice.shared.press(.home)
        sleep(2)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let empty = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        empty.press(forDuration: 1.6)
        sleep(1)
        let edit = springboard.buttons["Edit"]
        guard edit.waitForExistence(timeout: 5) else { dump("style-no-edit"); throw Skip.step("Edit") }
        edit.tap()
        let customize = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Customize'")).firstMatch
        guard customize.waitForExistence(timeout: 5) else { dump("style-no-customize"); throw Skip.step("Customize") }
        customize.tap()
        sleep(2)
        let choice = springboard.buttons.matching(NSPredicate(format: "label ==[c] %@", style)).firstMatch
        guard choice.waitForExistence(timeout: 5) else { dump("style-no-\(style)"); throw Skip.step(style) }
        choice.tap()
        sleep(2)
        // Out of the sheet and out of editing.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        sleep(1)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() } else { XCUIDevice.shared.press(.home) }
        sleep(2)
        // Back on the page the widgets were added to (the last).
        springboard.swipeLeft()
        sleep(2)
        shoot("\(tag)-\(fixture)")
    }

    /// The Lock Screen accessories (Battery overview's circular, rectangular and inline forms): the screen locked (XCTest's
    /// lock button), then Customize › Lock Screen › the widget row and the date line, from Volt's gallery. Steps that
    /// can't be found are dumped beside the shots.
    func testLockScreenAccessories() throws {
        let fixture = env["WIDGET_FIXTURE"] ?? "parked"
        let app = XCUIApplication()
        app.launchArguments = ["-voltWidgetFixture", fixture]
        app.launch()
        sleep(7)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        if env["WIDGET_SHOTS_ADD"] != "0" {
            lock()
            let screen = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            screen.press(forDuration: 1.8)
            sleep(2)
            let customize = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Customize'")).firstMatch
            guard customize.waitForExistence(timeout: 6) else { dump("lock-no-customize"); throw Skip.step("Customize") }
            customize.tap()
            sleep(2)
            let lockScreen = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Lock Screen'")).firstMatch
            if lockScreen.waitForExistence(timeout: 4) { lockScreen.tap(); sleep(2) }
            dump("lock-editing")
            // The date line: the inline accessory, from its chooser ("Volt, Battery overview, …").
            let dateLine = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'date' OR label CONTAINS[c] 'Dec' OR label CONTAINS[c] 'Fri' OR label CONTAINS[c] 'Sat'")).firstMatch
            if dateLine.waitForExistence(timeout: 4) {
                dateLine.tap()
                sleep(2)
                let voltInline = springboard.cells.matching(NSPredicate(format: "label BEGINSWITH 'Volt,'")).firstMatch
                var tries = 0
                while !voltInline.isHittable && tries < 8 { springboard.swipeUp(); tries += 1; usleep(600_000) }
                if voltInline.exists { voltInline.tap(); sleep(1) } else { dump("lock-no-volt-inline") }
                closeSheet()
            } else { dump("lock-no-date-line") }
            // The widget row under the clock: circular and rectangular, from Volt's gallery.
            let row = springboard.buttons.matching(NSPredicate(format: "identifier == 'grouped-widgets-reticle-view' OR label CONTAINS[c] 'Add Widgets' OR label CONTAINS[c] 'widget area'")).firstMatch
            guard row.waitForExistence(timeout: 6) else { dump("lock-no-widget-row"); throw Skip.step("widget row") }
            row.tap()
            sleep(2)
            dump("lock-gallery-open")
            let search = springboard.searchFields.firstMatch
            if search.waitForExistence(timeout: 3) { search.tap(); search.typeText("Volt"); sleep(2) }
            // The gallery lists apps as cells labelled with the app's name (no search field on the Lock Screen).
            let voltApp = springboard.cells.matching(NSPredicate(format: "label ==[c] 'Volt'")).firstMatch
            var tries = 0
            while !(voltApp.exists && voltApp.isHittable) && tries < 8 { springboard.swipeUp(); tries += 1; usleep(600_000) }
            if voltApp.exists { voltApp.tap() } else { dump("lock-no-volt"); throw Skip.step("Volt") }
            sleep(2)
            dump("lock-gallery")
            // Tap each Volt accessory offered (circular, then rectangular): each lands in the row.
            let offered = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Volt, ' OR label BEGINSWITH 'Battery overview'"))
            for i in 0..<min(2, offered.count) { offered.element(boundBy: i).tap(); sleep(1) }
            dump("lock-added")
            // Out of the gallery (Volt's page, then the app list under it), then the editor's Done.
            var sheets = 0
            while sheets < 3 && (springboard.buttons["Sheet Grabber"].exists
                    || springboard.buttons.matching(NSPredicate(format: "label ==[c] 'close'")).firstMatch.exists) {
                closeSheet(); sheets += 1
            }
            dump("lock-before-done")
            let done = springboard.buttons.matching(NSPredicate(format: "identifier == 'editing-done' OR label == 'Done'")).firstMatch
            if done.waitForExistence(timeout: 4) { done.tap(); sleep(3) } else { dump("lock-no-done") }
            dump("lock-after-done")
            XCUIDevice.shared.press(.home)
            sleep(2)
        }
        lock()
        shoot("\(tag)-\(fixture)")
    }

    /// The sheet over the Lock Screen's editor closed (its Close button, else its grabber dragged down, else a tap above it).
    private func closeSheet() {
        let close = springboard.buttons.matching(NSPredicate(format: "label ==[c] 'Close' OR label ==[c] 'close'")).firstMatch
        let grabber = springboard.buttons["Sheet Grabber"]
        if close.exists { close.tap() } else if grabber.exists {
            // A half-screen sheet: dragged down by its grabber (a tap above it would land on the date line).
            let from = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        } else { springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
        sleep(1)
    }

    /// The screen locked, then woken on the Lock Screen (XCTest's own lock button; the Simulator has no other).
    private func lock() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(2)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")) // woken, still locked
        sleep(3)
    }

    private func shoot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: out.appendingPathComponent(name + ".png"))
    }

    private func dump(_ step: String) {
        try? springboard.debugDescription.write(to: out.appendingPathComponent("\(tag)-\(step).txt"), atomically: true, encoding: .utf8)
        shoot("\(tag)-\(step)-debug")
    }

    /// Edit › Add Widget › search "Volt" › Volt › the kind (swiped to) › the size (swiped to) › Add Widget › Done.
    private func add(kindIndex: Int, sizeIndex: Int) throws {
        // Long-press an empty spot of the home page: the icons jiggle and Edit shows.
        let empty = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        empty.press(forDuration: 1.6)
        sleep(1)
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 5) {
            edit.tap()
            let addWidget = springboard.buttons["Add Widget"]
            guard addWidget.waitForExistence(timeout: 5) else { dump("no-add-widget"); throw Skip.step("Add Widget") }
            addWidget.tap()
        } else {
            let plus = springboard.buttons["Add Widget"]
            guard plus.waitForExistence(timeout: 5) else { dump("no-edit"); throw Skip.step("Edit") }
            plus.tap()
        }
        let search = springboard.searchFields.firstMatch
        guard search.waitForExistence(timeout: 8) else { dump("no-search"); throw Skip.step("search") }
        search.tap()
        search.typeText("Volt")
        sleep(2)
        let volt = springboard.cells.containing(.staticText, identifier: "Volt").firstMatch
        let voltButton = springboard.buttons["Volt"].firstMatch
        if volt.waitForExistence(timeout: 5) { volt.tap() } else if voltButton.exists { voltButton.tap() } else {
            dump("no-volt"); throw Skip.step("Volt")
        }
        sleep(2)
        // The gallery pages through every size of every kind, in order: count the pages to the one wanted.
        let pages = env["WIDGET_SHOTS_PAGES"].flatMap(Int.init) ?? 0
        let target = pageIndex(kind: kindIndex, size: sizeIndex) + pages
        for _ in 0..<target {
            let preview = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Volt, '")).firstMatch
            if preview.exists { preview.swipeLeft() } else { springboard.swipeLeft() }
            usleep(800_000)
        }
        // The sheet's button reads " Add Widget" (its icon first).
        let addButton = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        guard addButton.waitForExistence(timeout: 5) else { dump("no-add-button"); throw Skip.step("Add Widget button") }
        addButton.tap()
        sleep(2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() } else { XCUIDevice.shared.press(.home) }
        sleep(2)
    }

    /// The gallery's page for a kind and size: one page per home-screen size, in the bundle's order (the Live Activity
    /// has none; Battery overview's accessories are the Lock Screen's): Battery overview, Charging, Lock bar.
    private func pageIndex(kind: Int, size: Int) -> Int { kind + size }

    enum Skip: Error { case step(String) }
}
