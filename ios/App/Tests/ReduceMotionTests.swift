// Reduce Motion (census a11y-motion): Android's Motion collapses every animation to an instant change with animations
// off (Ui.motionEnabled). VoltMotion drops an animation with Reduce Motion on, and every animation in the iPhone's
// views either goes through it, reads Reduce Motion where it runs, or is listed below with what keeps it still.
import SwiftUI
import XCTest
@testable import Volt

final class ReduceMotionTests: XCTestCase {
    func testVoltMotionDropsTheAnimationWithReduceMotion() {
        let glide = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.18)
        XCTAssertNil(VoltMotion.animation(glide, reduce: true), "Reduce Motion: an instant change")
        XCTAssertEqual(VoltMotion.animation(glide, reduce: false), glide)
        XCTAssertNil(VoltMotion.animation(nil, reduce: false))
        var ran = 0
        XCTAssertEqual(VoltMotion.animate(reduce: true, glide) { ran += 1; return 7 }, 7, "the change still happens")
        XCTAssertEqual(VoltMotion.animate(reduce: false, glide) { ran += 1; return 8 }, 8)
        XCTAssertEqual(ran, 2)
    }

    /// Animations that stay still with Reduce Motion by a check outside their own line, each with that check.
    private static let gatedElsewhere: [(file: String, line: String, why: String)] = [
        ("Rides/RideListParts.swift", "withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.22)) { shown = 1 }",
         "the guard above sets shown = 1 at once with Reduce Motion"),
        ("Riding/RidingView.swift", "withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true }",
         "the dot dims only while snapshot.pulses, which RecordingPill.pulses turns off with Reduce Motion"),
        ("Search/SearchLanding.swift", ".animation(.easeInOut(duration: SearchLanding.flashSeconds / 2), value: landing.flashing == id)",
         "SearchLanding.flash never flashes with Reduce Motion"),
        ("Battery/ChargeHistoryViews.swift", "else { withAnimation(.easeInOut(duration: 0.28)) { scroll?.scrollTo(",
         "the else of `if reduceMotion` on the line above"),
        ("Battery/ChargeHistoryViews.swift", "withAnimation(.easeInOut(duration: 0.45)) { flashing = true }",
         "after `guard !reduceMotion`"),
        ("Battery/ChargeHistoryViews.swift", "withAnimation(.easeInOut(duration: 0.45)) { flashing = false }",
         "after `guard !reduceMotion`"),
        ("Widgets/WidgetsGrid.swift", ".animation(motion, value: editor.revision)", "motion is nil with Reduce Motion"),
    ]

    /// Every withAnimation and .animation(_:value:) in the views reads Reduce Motion: on its own line (reduceMotion,
    /// VoltMotion, voltAnimation) or by a check listed in gatedElsewhere. A new animation that moves things has to
    /// choose, so no gap creeps back (TimelineView(.animation) schedules are paused by their own flags).
    func testEveryAnimationInTheViewsReadsReduceMotion() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views").standardized
        let files = try XCTUnwrap(FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "the views were read")
        var ungated: [String] = []
        var listedSeen = Set<Int>()
        for file in files {
            // By its path under Sources/Views (the enumerator may resolve /var to /private/var, so no prefix arithmetic).
            guard let relative = file.path.components(separatedBy: "/Sources/Views/").last else { continue }
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() {
                guard line.contains("withAnimation") || line.contains(".animation(") else { continue }
                if line.contains("TimelineView(.animation") || line.contains("reduceMotion") || line.contains("VoltMotion")
                    || line.trimmingCharacters(in: .whitespaces).hasPrefix("//") || line.trimmingCharacters(in: .whitespaces).hasPrefix("///") {
                    continue
                }
                if let i = Self.gatedElsewhere.firstIndex(where: { $0.file == relative && line.contains($0.line) }) {
                    listedSeen.insert(i)
                    continue
                }
                if relative == "VoltMotion.swift" { continue }
                ungated.append("\(relative):\(n + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(ungated, [], "animations that ignore Reduce Motion: use VoltMotion or .voltAnimation")
        XCTAssertEqual(listedSeen.count, Self.gatedElsewhere.count, "a listed animation is gone: take it out of gatedElsewhere")
    }

    /// The eleven places this pass changed (Android's Motion: instant with animations off) go through VoltMotion.
    func testTheChangedPlacesUseVoltMotion() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views").standardized
        let expected: [(String, String)] = [
            ("Rides/RideHomeViews.swift", ".voltAnimation(.easeOut(duration: 0.2), value: rides.undoOffer)"),
            ("Rides/RideHomeViews.swift", ".voltAnimation(.easeOut(duration: 0.2), value: rides.message)"),
            ("LockBar.swift", "VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18))"),
            ("LockBar.swift", "settlingUntil = reduceMotion ? nil :"),
            ("ControlSheetViews.swift", "VoltMotion.animate(reduce: reduceMotion, .spring(duration: 0.26)) { check = true }"),
            ("Security/SetPinSheet.swift", "if !reduceMotion { withAnimation(.linear(duration: 0.32)) { shake += 1 } }"),
            ("Data/DataPage.swift", "VoltMotion.animate(reduce: reduceMotion, .easeInOut(duration: 0.18)) { selection = id }"),
            ("MoreReadingsView.swift", "VoltMotion.animate(reduce: reduceMotion) { choices.toggleOpen(\"r:\" + name) }"),
            ("Data/DataCharts.swift", "VoltMotion.animate(reduce: reduceMotion) { choices.toggleOpen(\"c:\" + name) }"),
            ("Service/MaintenanceForm.swift", ".voltAnimation(.default, value: mode)"),
            ("Service/MaintenanceSheets.swift", "VoltMotion.animate(reduce: reduceMotion) { earlier = true }"),
            ("Home/PageConnectionLineView.swift", ".voltAnimation(.easeInOut(duration: 0.22), value: shown)"),
            ("Battery/KeepOnViews.swift", ".voltAnimation(.easeInOut(duration: 0.25), value: showing)"),
            ("ChargingHero.swift", "VoltMotion.animate(reduce: reduceMotion, .easeInOut(duration: 0.2)) { switchTime() }"),
        ]
        for (file, snippet) in expected {
            let text = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(text.contains(snippet), file + ": " + snippet)
        }
    }
}
