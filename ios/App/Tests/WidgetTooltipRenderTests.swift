// Renders of the tooltips gap items 10, 13 and 14 add (Reported health's controller caveat, the editor bar's squares,
// Duplicate's reasons, Add widget's limit, Undo and Redo) as their popover draws them, in English and in German (the
// longest words), at default and the largest text size. Written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetTooltipRenderTests: XCTestCase {
    static let keys = ["dashboard_controller_reported", "dashboard_one_lock_widget", "dashboard_widget_limit",
                       "dashboard_duplicate_widget", "dashboard_undo", "dashboard_redo"]

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        for language in ["en", "de"] {
            for key in WidgetTooltipRenderTests.keys {
                let text = TextCatalog.render(key, language: language)
                XCTAssertFalse(text.isEmpty, "\(key) in \(language)")
                for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                    let image = draw(text, type: type)
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                        .appendingPathComponent("tooltip-\(key)-\(language)-\(tag).png"))
                }
            }
        }
    }

    @MainActor
    private func draw(_ text: String, type: DynamicTypeSize) -> UIImage {
        let size = CGSize(width: 340, height: 360)
        let bubble = WidgetTooltipBubble(text: text)
            .background(RoundedRectangle(cornerRadius: 12).fill(VoltPalette.surface))
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(white: 0.07))
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: bubble)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.3)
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
