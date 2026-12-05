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
        XCUIDevice.shared.press(.home)
        sleep(2)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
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
