// The app icon (Resources/Assets.xcassets/AppIcon.appiconset, from Android's launcher icon by Tools/app-icon.swift): the
// built app names it, so the home screen and an App Store upload find one. The catalog's 1024 px source is square and
// opaque, as App Store Connect requires.

import UIKit
import XCTest

final class AppIconTests: XCTestCase {
    func testTheBuiltAppNamesItsIcon() throws {
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let primary = try XCTUnwrap(icons["CFBundlePrimaryIcon"] as? [String: Any])
        XCTAssertEqual(primary["CFBundleIconName"] as? String, "AppIcon")
    }

    func testTheSourceIsASquareOpaque1024() throws {
        let png = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
        let image = try XCTUnwrap(UIImage(contentsOfFile: png.path)?.cgImage)
        XCTAssertEqual(image.width, 1024)
        XCTAssertEqual(image.height, 1024)
        XCTAssertTrue([.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo), "no alpha channel: \(image.alphaInfo.rawValue)")
    }
}
