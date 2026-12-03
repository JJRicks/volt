// Renders of the Live Activity's views (the shared Live/Shared views the extension draws): the lock screen and the
// Dynamic Island's compact, minimal and expanded forms, for each state, light and dark, default and the largest text
// size, and a long scooter name. Written only when RENDER_DIR is set (TEST_RUNNER_RENDER_DIR for xcodebuild). The
// island forms are drawn in a black capsule the island's size (iOS draws the real one): a check of the content only.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class LiveActivityRenderTests: XCTestCase {
    private func states() -> [(String, VoltLiveAttributes.ContentState, Bool)] {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: "volt-live-render")!, policyClock: ManualScheduler())
        let live = LiveActivities(center: FakeLiveActivityCenter(), model: model)
        let start = Int64(Date().timeIntervalSince1970 * 1000) - 754_000
        func f(_ change: (inout OngoingNotice.Facts) -> Void) -> OngoingNotice.Facts {
            var x = OngoingNotice.Facts(); x.scooterName = "UT5 MAX"; x.linked = true; change(&x); return x
        }
        var out: [(String, VoltLiveAttributes.ContentState, Bool)] = []
        out.append(("recording", live.state(f { $0.recording = true; $0.rideDistanceKm = 4.8; $0.rideStartWallMs = start }), false))
        out.append(("attention", live.state(f { $0.recording = true; $0.recordingError = L.rideSaveFailed }), false))
        out.append(("saving", live.state(f { $0.recording = true; $0.phoneSaving = true }), false))
        out.append(("measuring", live.state(f { $0.measureActive = true; $0.measureMinutesLeft = 7 }), false))
        out.append(("testing", live.state(f { $0.testStatus = L.testStatus(.waiting, leftMs: 125_000) }), false))
        out.append(("connected", live.state(f { $0.battery = 82 }), false))
        out.append(("stale", live.state(f { $0.recording = true; $0.rideDistanceKm = 4.8; $0.rideStartWallMs = start }), true))
        out.append(("stale-connected", live.state(f { $0.battery = 82 }), true))
        out.append(("lost-measuring", live.state(f { $0.linked = false; $0.measureActive = true; $0.measureMinutesLeft = 7 }), false))
        out.append(("lost-ride", live.state(f { $0.linked = false; $0.recording = true; $0.rideDistanceKm = 4.8; $0.rideStartWallMs = start }), false))
        out.append(("longname", live.state(f { $0.recording = true; $0.rideDistanceKm = 12.3; $0.rideStartWallMs = start
            $0.scooterName = "Grandpa's very long scooter name for the weekend rides" }), false))
        return out
    }

    /// The AX5 lock-screen card: iOS gives a Live Activity about 160 pt on the lock screen. Every state, at the default
    /// size and at the largest accessibility size, at the narrowest lock-screen width (an iPhone SE's, about 343 pt),
    /// fits; the default size isn't capped.
    @MainActor
    func testTheLockScreenCardFitsAtEveryTextSize() throws {
        XCTAssertGreaterThan(VoltLiveStyle.lockLargest, DynamicTypeSize.large, "never below the default size")
        var report: [String] = []
        for (name, state, stale) in states() {
            for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1, .accessibility5] {
                func height(_ only: VoltLiveLockScreen.Layout?) throws -> CGFloat {
                    let card = VoltLiveLockScreen(key: "volt:render", state: state, stale: stale, only: only)
                        .environment(\.dynamicTypeSize, size)
                    let renderer = ImageRenderer(content: card)
                    renderer.proposedSize = ProposedViewSize(width: 343, height: VoltLiveStyle.lockHeight)
                    renderer.scale = 1
                    return try XCTUnwrap(renderer.uiImage, name).size.height
                }
                // What iOS draws (the first layout that fits), and the last layout alone: the card always fits.
                let drawn = try height(nil), last = try height(.limited)
                let whole = try [VoltLiveLockScreen.Layout.beside, .buttonUp, .buttonUpNoName].map { try height($0) }
                report.append("\(name) \(size): drawn \(Int(drawn)), layouts \(whole.map { Int($0) }), limited \(Int(last))")
                XCTAssertLessThanOrEqual(drawn, VoltLiveStyle.lockHeight, "\(name) at \(size)")
                XCTAssertLessThanOrEqual(last, VoltLiveStyle.lockHeight, "\(name) at \(size): the last layout")
                // At the default size nothing is cut: one of the whole layouts fits.
                if size == .large { XCTAssertLessThanOrEqual(whole.min() ?? .infinity, VoltLiveStyle.lockHeight, "\(name) at the default size") }
            }
        }
        print(report.joined(separator: "\n"))
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        for (name, state, stale) in states() {
            for scheme in [ColorScheme.light, .dark] {
                for (tag, size) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                    // The lock screen's box as iOS gives it: 343 pt wide (the narrowest), at most 160 pt tall.
                    let lock = VoltLiveLockScreen(key: "volt:render", state: state, stale: stale)
                        .frame(width: 343, height: VoltLiveStyle.lockHeight, alignment: .top)
                        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))
                    let island = VStack(spacing: 16) {
                        HStack {
                            VoltLiveIcon(state: state, stale: stale)
                            Spacer(minLength: 0)
                            VoltLiveCompactReading(state: state, stale: stale)
                        }
                        .padding(.horizontal, 14).frame(width: 250, height: 37).background(Capsule().fill(.black))
                        .environment(\.colorScheme, .dark)
                        VoltLiveIcon(state: state, stale: stale).frame(width: 37, height: 37).background(Circle().fill(.black))
                            .environment(\.colorScheme, .dark)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VoltLiveIcon(state: state, stale: stale).font(.title2)
                                Text(state.lost(stale) ? state.lostTitle(stale) : state.title).font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline)).lineLimit(2)
                                Spacer()
                                VoltLiveCompactReading(state: state, stale: stale)
                            }
                            ViewThatFits(in: .horizontal) {
                                VoltLiveExpandedBottom(key: "volt:render", state: state, stale: stale, stacked: false)
                                VoltLiveExpandedBottom(key: "volt:render", state: state, stale: stale, stacked: true)
                            }
                        }
                        .padding(18).frame(width: 370).background(RoundedRectangle(cornerRadius: 44).fill(.black))
                        .environment(\.colorScheme, .dark)
                    }
                    .padding(12)
                    .dynamicTypeSize(...VoltLiveStyle.islandLargest)
                    .background(scheme == .dark ? Color.black.opacity(0.85) : Color.white)
                    let page = VStack(spacing: 20) { lock; island }
                        .padding(16)
                        .background(scheme == .dark ? Color.black : Color(white: 0.85))
                        .environment(\.colorScheme, scheme)
                        .environment(\.dynamicTypeSize, size)
                    let renderer = ImageRenderer(content: page)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    let file = URL(fileURLWithPath: dir).appendingPathComponent("live-\(name)-\(scheme == .dark ? "dark" : "light")-\(tag).png")
                    try XCTUnwrap(image.pngData()).write(to: file)
                }
            }
        }
    }
}
