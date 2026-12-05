// About's version line in Android's versionName form (build.sh's navee_version_name, the iPhone's
// Config/version-name.sh): "Volt 0.1.0" for a release build, "Volt 0.1.0-dev+abc1234" for any other, from the bundle's
// own values set at build time. Renders of About's top at 375 pt, default and largest text, written only when RENDER_DIR
// is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class AboutVersionTests: XCTestCase {
    func testTheNameIsTheBuildsVersionName() {
        XCTAssertEqual(AppVersionName.name(["voltVersionName": "0.1.0-dev+abc1234", "CFBundleShortVersionString": "0.1.0"]),
                       "0.1.0-dev+abc1234")
        XCTAssertEqual(AppVersionName.name(["voltVersionName": "0.1.0", "CFBundleShortVersionString": "0.1.0"]), "0.1.0",
                       "a release build")
        XCTAssertEqual(AppVersionName.name(["CFBundleShortVersionString": "0.1.0"]), "0.1.0", "no build value: the bundle's version")
        XCTAssertEqual(AppVersionName.name(["voltVersionName": "$(MARKETING_VERSION)-dev", "CFBundleShortVersionString": "0.1.0"]),
                       "0.1.0", "never an unexpanded build setting")
        XCTAssertEqual(AppVersionName.name([:]), "unknown")
    }

    func testTheFormIsAndroidsVersionName() {
        for good in ["0.1.0", "2.0.7", "1.11.1-dev", "1.11.1-dev+abc1234", "1.11.1-dev+abc1234-dirty", "1.2.3.4-dev+0123456789ab"] {
            XCTAssertTrue(AppVersionName.wellFormed(good), good)
        }
        for bad in ["", "unknown", "v1.2.3", "1", "1.2.3-beta", "1.2.3-dev+ABC1234", "1.2.3-dev+abc12", "1.2.3-dirty",
                    "1.2.3-dev+abc1234-dirty-x", "1.2.3 -dev"] {
            XCTAssertFalse(AppVersionName.wellFormed(bad), bad)
        }
    }

    /// This build's own line: set at build time, the bundle's version with a development marker (tests never run a
    /// release build), and the About line carries it whole.
    func testThisBuildCarriesItsVersionName() throws {
        let name = AppVersionName.name
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        XCTAssertTrue(AppVersionName.wellFormed(name), name)
        XCTAssertTrue(name.hasPrefix(version + "-dev"), name)
        XCTAssertEqual(L.aboutVersion(name), TextCatalog.string("more_about_version", name))
        XCTAssertTrue(L.aboutVersion(name).contains(name))
        XCTAssertTrue(L.settingsFooter(name).contains(name))
    }

    /// #893 r1: reports, diagnostics and exports carry the same name as About (Android's AppVersion.name everywhere);
    /// the DEBUG What's new notes head their section with the numeric version, so the parser finds them for a dev build.
    func testReportsAndTheWhatsNewFixtureUseTheRightVersion() throws {
        XCTAssertEqual(AppModel.appVersion, AppVersionName.name)
        XCTAssertEqual(CrashRecord.version(AppModel.appVersion), AppVersionName.name, "the crash record keeps it whole")
        let number = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        XCTAssertEqual(AppVersionName.number, number)
        XCTAssertTrue(WhatsNewRenderNotes.text.hasPrefix("## " + number + " "))
        XCTAssertNotNil(WhatsNewRenderNotes.notes, "a dev build still finds the fixture's notes")
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let suite = "volt-about-version-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: suite)!)
        for (label, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
            for scheme in [ColorScheme.light, .dark] {
                let image = render(model, size, scheme)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("about-version-375-\(label)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }

    @MainActor
    private func render(_ model: AppModel, _ type: DynamicTypeSize, _ scheme: ColorScheme) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: 375, height: 667)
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
