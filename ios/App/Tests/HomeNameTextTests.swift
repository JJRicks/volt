// Home's scooter name in its header (G01, final checkpoint): Saira's real widths, at the default and the largest
// non-accessibility text size. The name breaks only at spaces and a word too long for its line ends in "…" (HomeNameLines).
import XCTest
import SwiftUI
import UIKit
import VoltKit
@testable import Volt

final class HomeNameTextTests: XCTestCase {
    private func width(_ text: String, _ font: UIFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    /// "Wanderlus|t" (375, default) and "Wanderl|ust" (xxxLarge) before: one line ending in "…" now.
    func testOneWordTooLongIsCutNotBroken() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            let font = VoltType.homeName.uiFont(size)
            let room = width("Wanderlust", font) - 1
            let lines = HomeNameText.lines("Wanderlust", room: room, font: font)
            XCTAssertEqual(lines.count, 1, "\(size)")
            XCTAssertTrue(lines[0].hasPrefix("Wanderl") && lines[0].hasSuffix("\u{2026}"), "\(size): \(lines)")
            XCTAssertLessThanOrEqual(width(lines[0], font), room, "\(size)")
        }
    }

    /// "Simulat|ed UT5|MAX" before: whole words on two lines now.
    func testWordsWrapAtSpaces() {
        let font = VoltType.homeName.uiFont(.xxxLarge)
        let room = width("Simulated", font) + 2
        XCTAssertGreaterThanOrEqual(room, width("UT5 MAX", font))
        XCTAssertEqual(HomeNameText.lines("Simulated UT5 MAX", room: room, font: font), ["Simulated", "UT5 MAX"])
        // Room for it all: one line.
        XCTAssertEqual(HomeNameText.lines("Simulated UT5 MAX", room: 1000, font: font), ["Simulated UT5 MAX"])
    }

    /// Clean's smaller name is laid out against its room at full size, as CleanHeaderFit measures.
    func testCleanScaleMeasuresAtFullSize() {
        let font = VoltType.homeName.uiFont(.large)
        let name = "The very long name of my weekday commuter scooter"
        let fit = CleanHomeHeader.fit(name, rowWidth: 343, font: font)
        let room = CGFloat(CleanHeaderFit.nameRoomDp(343))
        let lines = HomeNameText.lines(name, room: room, maxLines: fit.lines, scale: fit.scale, font: font)
        XCTAssertLessThanOrEqual(lines.count, fit.lines)
        for line in lines { XCTAssertLessThanOrEqual(width(line, font) * CGFloat(fit.scale), room + 0.5, line) }
        if !fit.clipped { XCTAssertEqual(lines.joined(separator: " "), name) }
    }

    /// Unmeasured (the first layout): the whole name on one line.
    func testUnmeasuredIsOneLine() {
        XCTAssertEqual(HomeNameText.lines("Wanderlust Commuter", room: 0, font: VoltType.homeName.uiFont(.large)), ["Wanderlust Commuter"])
    }
}
