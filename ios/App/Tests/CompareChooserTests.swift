// Compare two rides' chooser (RidesScreen.chooseComparison, parity C22; #1061 r1): Android's AlertDialog keeps Cancel /
// Compare under its scrolling list, so the iPhone's dialog sheet pins its footer (VoltSheet.pinsFooter) however many
// rides are saved. Hosted: the chooser presented as a sheet in a 375 x 667 window with 40 rides; and (only with
// RENDER_DIR) renders at 320, 375 and 440 pt, dark and light, default and largest text: rd1b-compare-many-*.png.

import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

@MainActor
final class CompareChooserTests: XCTestCase {
    /// `count` finished rides, newest first (as All rides lists them), a day apart.
    static func rides(_ count: Int) -> [RideStore.Summary] {
        (0..<count).reversed().map { i in
            let wall: Int64 = 1_791_806_400_000 + Int64(i) * 86_400_000
            return RideStore.Summary(RideStore.Accumulator(id: "ride-\(i)", scooterId: "UT5", label: "Ride \(i + 1)",
                                                           wallMs: wall, monoMs: 0, direction: .UNCONFIRMED))
        }
    }

    /// The rule: a tall sheet's footer follows its content, except where the sheet pins it; the keyboard pins it anyway,
    /// and a sheet that fits is unchanged by the option.
    func testOnlyAPinningSheetKeepsItsFooterWhenTall() {
        XCTAssertTrue(VoltSheetFit.flows(wanted: 1478, available: 759, safeBottom: 34, pad: 0), "every other sheet, as before")
        XCTAssertFalse(VoltSheetFit.flows(wanted: 1478, available: 759, safeBottom: 34, pad: 0, pinsFooter: true))
        XCTAssertFalse(VoltSheetFit.flows(wanted: 372, available: 372, safeBottom: 34, pad: 0, pinsFooter: true))
        XCTAssertFalse(VoltSheetFit.flows(wanted: 862, available: 485, safeBottom: 308, pad: 0, pinsFooter: true))
        XCTAssertTrue(VoltSheetFit.tight(wanted: 1478, available: 759, safeBottom: 34, pad: 0), "the title still scrolls when tight")
    }

    /// 40 rides at 375 x 667 (an iPhone SE's screen), default and largest text: the list scrolls, and Cancel and Compare
    /// sit inside the visible sheet, under the list (not in its scroll), before and after the list is scrolled.
    func testCompareStaysInViewOverALongList() throws {
        try XCTSkipIf(UIApplication.shared.applicationState == .background, "Volt is in the background (#1049)")
        for type in [DynamicTypeSize.large, .accessibility5] {
            try withAccessibility {
                let chooser = CompareChooser(rides: Self.rides(40), units: UnitPreferences.unitsDefault, picked: ["ride-39", "ride-38"]) { _ in }
                let (window, host) = present(chooser, width: 375, height: 667, type: type)
                defer { host.presentedViewController?.dismiss(animated: false); window.isHidden = true; window.rootViewController = nil }
                let sheet = try XCTUnwrap(host.presentedViewController?.view, "\(type): the sheet is up")
                let visible = sheet.convert(sheet.bounds, to: nil).intersection(window.bounds)
                let scroll = try XCTUnwrap(Self.all(UIScrollView.self, in: sheet).first { $0.contentSize.height > $0.bounds.height + 100 },
                                           "\(type): the ride list scrolls")
                let list = scroll.convert(scroll.bounds, to: nil)
                for pass in 0..<2 {
                    if pass == 1 {
                        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
                        settle(0.3)
                    }
                    // The buttons by what VoiceOver reads (SwiftUI's elements don't hand their identifiers to UIKit's
                    // UIAccessibilityIdentification here): VoltDialogButtons' compare-go and compare-cancel.
                    for (id, label) in [("compare-go", L.compareAction), ("compare-cancel", L.cancel)] {
                        let frame = try XCTUnwrap(self.frame(label: label, in: window), "\(type): \(id) is in the sheet")
                        XCTAssertGreaterThanOrEqual(frame.minY, visible.minY - 0.5, "\(type) pass \(pass): \(id) below the sheet's top")
                        XCTAssertLessThanOrEqual(frame.maxY, visible.maxY + 0.5, "\(type) pass \(pass): \(id) above the sheet's foot: \(frame) in \(visible)")
                        XCTAssertGreaterThanOrEqual(frame.minY, list.maxY - 1, "\(type) pass \(pass): \(id) under the list, not in its scroll")
                    }
                }
            }
        }
    }

    // MARK: Renders (RENDER_DIR)

    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        for width: CGFloat in [320, 375, 440] {
            for (tag, type) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                for scheme in [UIUserInterfaceStyle.dark, .light] {
                    let chooser = CompareChooser(rides: Self.rides(40), units: UnitPreferences.unitsDefault, picked: ["ride-39", "ride-38"]) { _ in }
                    let (window, host) = present(chooser, width: width, height: 667, type: type, scheme: scheme)
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 2
                    let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                        for layer in window.subviews { layer.drawHierarchy(in: layer.frame, afterScreenUpdates: true) }
                    }
                    host.presentedViewController?.dismiss(animated: false)
                    window.isHidden = true
                    window.rootViewController = nil
                    let file = "rd1b-compare-many-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag).png"
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                }
            }
        }
    }

    // MARK: helpers

    /// `view` as a sheet over a plain page, as All rides presents the chooser.
    private func present<V: View>(_ view: V, width: CGFloat, height: CGFloat, type: DynamicTypeSize,
                                  scheme: UIUserInterfaceStyle = .dark) -> (UIWindow, UIViewController) {
        let saved = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(saved) }
        let page = VoltPalette.background.ignoresSafeArea().sheet(isPresented: .constant(true)) {
            view.environment(\.dynamicTypeSize, type)
        }
        let host = UIHostingController(rootView: page.environment(\.dynamicTypeSize, type))
        let category: UIContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        host.overrideUserInterfaceStyle = scheme
        host.traitOverrides.preferredContentSizeCategory = category
        let window = PageHeaderRenderTests.sceneWindow(width: width, height: height)
        window.overrideUserInterfaceStyle = scheme
        window.traitOverrides.preferredContentSizeCategory = category
        window.rootViewController = host
        window.makeKeyAndVisible()
        settle(1.0)
        return (window, host)
    }

    /// The frame (in the window) of the one accessibility element under `window` that reads `label`.
    private func frame(label: String, in window: UIWindow) -> CGRect? {
        let found = elements(window).filter { $0.isAccessibilityElement && $0.accessibilityLabel == label }
        guard found.count == 1, let element = found.first else { return nil }
        return window.convert(element.accessibilityFrame, from: window.screen.coordinateSpace)
    }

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

    private func settle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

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
