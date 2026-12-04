// Renders of the Live Activity's views (the shared Live/Shared views the extension draws): the lock screen and the
// Dynamic Island's compact, minimal and expanded forms, for each state, light and dark, default and the largest text
// size, and a long scooter name. Written only when RENDER_DIR is set (TEST_RUNNER_RENDER_DIR for xcodebuild). The
// island forms are drawn in a black capsule the island's size (iOS draws the real one): a check of the content only.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class LiveActivityRenderTests: XCTestCase {
    /// Every check and render at both clocks: Settings' time format set to 12 and to 24 hours (the phone's own setting
    /// otherwise decides, and a 12-hour "6:27 PM" is wider than "18:27": Dec 3 2026, the charge-recording card fit
    /// 160 pt only with the 24-hour clock of the Mac that ran these tests).
    static let clocks = ["12h", "24h"]
    /// Settings' time format set to `clock`; returns what puts it back.
    private func setClock(_ clock: String) -> () -> Void {
        let key = PrefsRegistry.App.timeFormat.name
        let before = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(clock, forKey: key)
        return { UserDefaults.standard.set(before, forKey: key) }
    }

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
        out += chargeStates(live)
        return out
    }

    /// Live charging's form (ChargeLiveHub.Card through LiveActivities.chargeState): charging to the limit with a finish
    /// time and power, estimating, waiting for a schedule, out of reach, stale, the Level and Hidden lock screen choices,
    /// a model without a limit with a battery alert's point, a charge recording's card, a long name.
    static let chargeNow: Int64 = 1_796_000_000_000
    func chargeStates(_ live: LiveActivities) -> [(String, VoltLiveAttributes.ContentState, Bool)] {
        func card(_ change: (inout ChargeLiveState.Input) -> Void, alertAt: Int? = nil, chip: ChargeLiveState.Chip = .level,
                  recording: Bool = false) -> ChargeLiveHub.Card {
            var input = ChargeLiveState.Input()
            input.percent = 62; input.limit = 80; input.minutesLeft = 34; input.watts = 412; input.scooter = "UT5 MAX"
            input.nowWall = LiveActivityRenderTests.chargeNow
            change(&input)
            let state = ChargeLiveState.of(input, clock: { L.clock($0) })
            let words = ChargeLiveUpdate.words(state, recordingStopped: false, recordingTitle: "", levelTitle: nil, recordingStatus: "")
            return ChargeLiveHub.Card(live: state, words: words, bar: ChargeLiveUpdate.of(state, alertAt: alertAt, chip: chip), recording: recording)
        }
        var out: [(String, VoltLiveAttributes.ContentState, Bool)] = []
        out.append(("livecharge-charging", live.chargeState(card { _ in }), false))
        out.append(("livecharge-finish-chip", live.chargeState(card({ _ in }, chip: .finish)), false))
        out.append(("livecharge-estimating", live.chargeState(card { $0.minutesLeft = nil; $0.watts = 96 }), false))
        out.append(("livecharge-waiting", live.chargeState(card {
            $0.waiting = true; $0.startWallMs = LiveActivityRenderTests.chargeNow + 3 * 3_600_000
            $0.doneByWallMs = LiveActivityRenderTests.chargeNow + 7 * 3_600_000 }), false))
        out.append(("livecharge-reconnecting", live.chargeState(card { $0.reconnecting = true; $0.percentStale = true }, linked: false), false))
        out.append(("livecharge-stale", live.chargeState(card { _ in }), true))
        out.append(("livecharge-level", live.chargeState(card { $0.detail = .level }), false))
        out.append(("livecharge-hidden", live.chargeState(card { $0.detail = .hidden }), false))
        out.append(("livecharge-nolimit-alert", live.chargeState(card({ $0.limit = nil; $0.percent = 71 }, alertAt: 90)), false))
        out.append(("livecharge-recording", live.chargeState(card({ _ in }, recording: true)), false))
        out.append(("livecharge-longname", live.chargeState(card { $0.scooter = "Grandpa's very long scooter name for the weekend rides" }), false))
        return out
    }

    /// The AX5 lock-screen card: iOS gives a Live Activity about 160 pt on the lock screen. Every state, at the default
    /// size and at the largest accessibility size, at the narrowest lock-screen width (an iPhone SE's, about 343 pt),
    /// fits; the default size isn't capped.
    @MainActor
    func testTheLockScreenCardFitsAtEveryTextSize() throws {
        XCTAssertGreaterThan(VoltLiveStyle.lockLargest, DynamicTypeSize.large, "never below the default size")
        var report: [String] = []
        for clock in Self.clocks {
        let restore = setClock(clock)
        defer { restore() }
        for (name, state, stale) in states() {
            for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1, .accessibility5] {
                func height(_ only: VoltLiveLockScreen.Layout?) throws -> CGFloat {
                    let card = VoltLiveLockScreen(key: "volt:render", state: state, stale: stale, only: only)
                        .environment(\.dynamicTypeSize, size)
                    let renderer = ImageRenderer(content: card)
                    renderer.proposedSize = ProposedViewSize(width: 343, height: nil)
                    renderer.scale = 1
                    return try XCTUnwrap(renderer.uiImage, name).size.height
                }
                // Each layout at its own height: iOS draws the first that fits (ViewThatFits), and the last always fits.
                let last = try height(.limited)
                let whole = try VoltLiveLockScreen.Layout.ladder(state.actionLabelNarrow?.count ?? 0).filter { $0 != .limited }.map { try height($0) }
                let drawn = whole.first { $0 <= VoltLiveStyle.lockHeight } ?? last
                report.append("\(name) \(clock) \(size): layouts \(whole.map { Int($0) }), limited \(Int(last)), drawn \(Int(drawn))")
                XCTAssertLessThanOrEqual(last, VoltLiveStyle.lockHeight, "\(name) \(clock) at \(size): the last layout")
                // At the default size nothing is cut: one of the whole layouts fits.
                if size == .large { XCTAssertLessThanOrEqual(whole.min() ?? .infinity, VoltLiveStyle.lockHeight, "\(name) \(clock) at the default size") }
            }
        }
        }
        print(report.joined(separator: "\n"))
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        for clock in Self.clocks {
        let restore = setClock(clock)
        defer { restore() }
        for (name, state, stale) in states() {
            for scheme in [ColorScheme.light, .dark] {
                for (tag, size) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                    // The lock screen's box as iOS gives it: 343 pt wide (the narrowest), at most 160 pt tall.
                    let lock = VoltLiveLockScreen(key: "volt:render", state: state, stale: stale)
                        .frame(width: 343, height: VoltLiveStyle.lockHeight, alignment: .top)
                        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))
                    let island = VStack(spacing: 16) {
                        HStack {
                            VoltLiveIcon(state: state, stale: stale, dial: false)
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
                    let file = URL(fileURLWithPath: dir).appendingPathComponent((name.hasPrefix("livecharge") ? "" : "live-") + "\(name)-\(scheme == .dark ? "dark" : "light")-\(tag)-\(clock).png")
                    try XCTUnwrap(image.pngData()).write(to: file)
                }
            }
        }
        }
    }
}
