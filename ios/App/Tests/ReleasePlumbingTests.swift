// What the built app carries for a store upload (ios/README.md, "Releasing"): one build number in the app and its widget
// extension, Android's versionCode in it, the launch screen's colour (Android's launch window, volt_bg), and the
// identifiers Config/Volt.xcconfig sets (ios/RELEASE-IDENTIFIERS.md) as the code reads them back.

import UIKit
import VoltKit
import XCTest
@testable import Volt

final class ReleasePlumbingTests: XCTestCase {
    private func info(_ bundle: Bundle, _ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
    private func widgets() throws -> Bundle {
        let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("VoltLive.appex"))
        return try XCTUnwrap(Bundle(url: url), "the widget extension is embedded")
    }

    /// Config/build-number.sh wrote the same number into both bundles: versionCode × 100000 + the commits since its
    /// bump, or the project's placeholder in a tree with no AndroidManifest.xml.
    func testTheAppAndItsWidgetsCarryOneBuildNumber() throws {
        let app = try XCTUnwrap(info(.main, "CFBundleVersion"))
        XCTAssertEqual(info(try widgets(), "CFBundleVersion"), app)
        let number = try XCTUnwrap(Int64(app), "numeric: \(app)")
        if number != 1 {
            XCTAssertEqual(number / 100_000, Int64(AppBackup.ANDROID_VERSION_CODE), "\(number) starts with Android's versionCode")
        }
        XCTAssertEqual(AppModel.buildNumber, number, "Diagnostics' version_code")
    }

    func testTheLaunchScreenIsVoltsDarkPage() throws {
        let screen = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        XCTAssertEqual(screen["UIColorName"] as? String, "LaunchBackground")
        let color = try XCTUnwrap(UIColor(named: "LaunchBackground", in: .main, compatibleWith: nil))
        for style in [UIUserInterfaceStyle.light, .dark] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual([r, g, b, a].map { Int(($0 * 255).rounded()) }, [0x11, 0x12, 0x11, 255], "#111211 in \(style.rawValue)")
        }
    }

    func testTheIdentifiersReadBack() throws {
        XCTAssertEqual(VoltIdentifiers.urlScheme, "volt")
        let types = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        XCTAssertEqual(types.first?["CFBundleURLSchemes"] as? [String], [VoltIdentifiers.urlScheme], "the declared scheme")
        let live = try widgets()
        XCTAssertEqual(info(live, "VoltURLScheme"), VoltIdentifiers.urlScheme, "the Lock bar widget's link")
        let group = try XCTUnwrap(info(.main, "VoltAppGroup"))
        XCTAssertEqual(group, "group." + (Bundle.main.bundleIdentifier ?? ""))
        XCTAssertEqual(info(live, "VoltAppGroup"), group)
        XCTAssertEqual(MaintenanceJob.identifier, "com.jjricks.volt.maintenance-check")
        let declared = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]])
        XCTAssertEqual(declared.compactMap { $0["UTTypeIdentifier"] as? String }, ["com.jjricks.volt.backup", "com.jjricks.volt.rides"])
        let opened = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        XCTAssertEqual(opened.first?["LSItemContentTypes"] as? [String], ["com.jjricks.volt.backup", "com.jjricks.volt.rides"])
    }
}
