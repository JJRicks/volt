// About & permissions › Your data's Privacy policy row (iPhone only; App Store guideline 5.1.1(i)): its words come from
// the catalog, and PrivacyPolicy.url is a valid https link to the policy. Renders of About's Your data part at 375 pt,
// default and largest text, light and dark, written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class PrivacyPolicyRowTests: XCTestCase {
    func testTheRowsWordsAndLink() throws {
        XCTAssertEqual(L.aboutPrivacyPolicy, TextCatalog.string("ios_about_privacy_policy"))
        XCTAssertEqual(L.aboutPrivacyPolicy, "Privacy policy")
        let url = try XCTUnwrap(URL(string: PrivacyPolicy.url))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertNotNil(url.host)
        XCTAssertEqual(url.lastPathComponent, "PRIVACY.md", "the policy is PRIVACY.md until it gets its own home")
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let suite = "volt-privacy-row-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: suite)!)
        for (label, size, height) in [("default", DynamicTypeSize.large, 1000.0), ("largest", .accessibility5, 2600.0)] {
            for scheme in [ColorScheme.light, .dark] {
                let image = render(model, size, scheme, height: height)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("about-privacy-policy-375-\(label)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }

    /// The whole About page, tall enough that Your data shows (AboutVersionTests' render, taller).
    @MainActor
    private func render(_ model: AppModel, _ type: DynamicTypeSize, _ scheme: ColorScheme, height: Double) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: 375, height: height)
        let page = NavigationStack { AboutView() }
            .environment(\.dynamicTypeSize, type)
            .environmentObject(model).environmentObject(Router())
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: frame)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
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
