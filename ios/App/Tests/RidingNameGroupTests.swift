// Halo's paired names (RidingScreen.NameGroup): the two tiles under the ring, and its strip, show their names one way,
// both names or both icons, never a word beside an icon because one name is longer (#779's riding finding 3).

import XCTest
import SwiftUI
import UIKit
import VoltKit
@testable import Volt

final class RidingNameGroupTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
    }

    /// Hosts two grouped ladders at the given widths and returns what each member offered its group.
    private func members(_ first: CGFloat, _ second: CGFloat, trip: [String] = ["Trip"], battery: [String] = ["Battery level", "Battery"]) -> [Int: RidingNameFit] {
        var seen: [Int: RidingNameFit] = [:]
        let view = HStack(spacing: 0) {
            RidingLadder(rungs: trip, size: 15, color: .white, icon: "trip", member: 0, content: RidingLayout.TRIP)
                .frame(width: first, alignment: .leading)
            RidingLadder(rungs: battery, size: 15, color: .white, icon: "battery", member: 1, content: RidingLayout.BATTERY)
                .frame(width: second, alignment: .leading)
            Spacer(minLength: 0)
        }
        .onPreferenceChange(RidingNameFitKey.self) { seen = $0 }
        .ridingNameGroup()
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 120))
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        window = w
        for _ in 0..<50 where seen.count < 2 || seen.values.contains(where: { $0.fit == RidingNameGroup.UNMEASURED }) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return seen
    }

    /// A width change on the same screen (a turn sideways, a larger text size) moves each member's fit, and the group's
    /// choice follows both ways.
    func testTheChoiceFollowsAWidthChange() {
        let room = Room()
        var seen: [Int: RidingNameFit] = [:]
        let view = GroupPair(room: room).onPreferenceChange(RidingNameFitKey.self) { seen = $0 }.ridingNameGroup()
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 120))
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        window = w
        func settle(_ until: () -> Bool) { for _ in 0..<50 where !until() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        settle { seen[1]?.fit == 0 }
        XCTAssertEqual(seen[1]?.fit, 0)
        XCTAssertFalse(RidingNameGroupHolder.icons(seen))
        room.second = 8
        settle { seen[1]?.fit == -1 }
        XCTAssertEqual(seen[1]?.fit, -1, "narrowed: no rung fits")
        XCTAssertTrue(RidingNameGroupHolder.icons(seen), "both icons")
        room.second = 200
        settle { seen[1]?.fit == 0 }
        XCTAssertEqual(seen[1]?.fit, 0, "widened again")
        XCTAssertFalse(RidingNameGroupHolder.icons(seen), "both names again")
    }

    /// #782 r1: a grouped member whose names shrink while it shows its third (inferred regen's three names back to
    /// Power when regen ends) draws without trapping, and its fit is read afresh for the new names.
    func testAMemberWhoseNamesShrinkIsMeasuredAgain() {
        let names = Names(["Regen power, direction unknown", "Regen power", "Power"], width: 60)
        var seen: [Int: RidingNameFit] = [:]
        host(NamedPair(names: names).onPreferenceChange(RidingNameFitKey.self) { seen = $0 }.ridingNameGroup())
        settle { seen[1]?.fit == 2 }
        XCTAssertEqual(seen[1]?.fit, 2, "only Power fits")
        names.rungs = ["Power"]
        settle { seen[1]?.fit == 0 }
        XCTAssertEqual(seen[1]?.fit, 0, "measured again: its one name")
        XCTAssertFalse(RidingNameGroupHolder.icons(seen))
        names.rungs = ["Regen power, direction unknown", "Regen power", "Power"]
        settle { seen[1]?.fit == 2 }
        XCTAssertEqual(seen[1]?.fit, 2, "and back")
    }

    /// #782 r1: the layout editor gives a spot on its short rung another, one-name reading (and its icon and content):
    /// no trap, and the new name is measured.
    func testALayoutEditorSwapIsMeasuredAgain() {
        let names = Names(["Battery level", "Battery"], width: 80)
        var seen: [Int: RidingNameFit] = [:]
        host(NamedPair(names: names).onPreferenceChange(RidingNameFitKey.self) { seen = $0 }.ridingNameGroup())
        settle { seen[1]?.fit == 1 }
        XCTAssertEqual(seen[1]?.fit, 1, "Battery, its short rung")
        names.swap(["Ride time"], icon: "stopwatch", content: RidingLayout.RIDE_TIME)
        settle { seen[1]?.fit == 0 && seen[1]?.content == RidingLayout.RIDE_TIME }
        XCTAssertEqual(seen[1]?.fit, 0, "Ride time fits")
        XCTAssertEqual(seen[1]?.content, RidingLayout.RIDE_TIME)
        names.swap(["Range at this pace"], icon: "route", content: RidingLayout.RANGE_AT_PACE)
        settle { seen[1]?.fit == -1 && seen[1]?.content == RidingLayout.RANGE_AT_PACE }
        XCTAssertEqual(seen[1]?.fit, -1, "too long for its room")
        XCTAssertTrue(RidingNameGroupHolder.icons(seen), "both icons")
    }

    private func host<V: View>(_ view: V) {
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 120))
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        window = w
    }

    private func settle(_ until: () -> Bool) {
        for _ in 0..<50 where !until() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    /// One tile's name has no room: both show their icons.
    func testOneNameWithoutRoomTurnsBothToIcons() {
        let m = members(200, 8)
        XCTAssertEqual(m[0]?.fit, 0, "Trip fits")
        XCTAssertEqual(m[1]?.fit, -1, "no Battery rung fits")
        XCTAssertEqual(m[1]?.icon, "battery")
        XCTAssertTrue(RidingNameGroupHolder.icons(m), "both icons")
    }

    /// Both have room: both names, the battery on its first rung that fits.
    func testBothNamesWhenBothFit() {
        let m = members(200, 200)
        XCTAssertEqual(m[0]?.fit, 0)
        XCTAssertEqual(m[1]?.fit, 0, "Battery level fits")
        XCTAssertFalse(RidingNameGroupHolder.icons(m), "both names")
        let short = members(200, 70)
        XCTAssertEqual(short[1]?.fit, 1, "Battery, the shorter rung")
        XCTAssertFalse(RidingNameGroupHolder.icons(short), "a shorter name is still a name")
    }
}

private final class Room: ObservableObject {
    @Published var second: CGFloat = 200
}

private struct GroupPair: View {
    @ObservedObject var room: Room
    var body: some View {
        HStack(spacing: 0) {
            RidingLadder(rungs: ["Trip"], size: 15, color: .white, icon: "trip", member: 0, content: RidingLayout.TRIP)
                .frame(width: 200, alignment: .leading)
            RidingLadder(rungs: ["Battery level", "Battery"], size: 15, color: .white, icon: "battery", member: 1, content: RidingLayout.BATTERY)
                .frame(width: room.second, alignment: .leading)
            Spacer(minLength: 0)
        }
    }
}

private final class Names: ObservableObject {
    @Published var rungs: [String]
    @Published var icon = "battery"
    @Published var content: String? = RidingLayout.BATTERY
    let width: CGFloat
    init(_ rungs: [String], width: CGFloat) { self.rungs = rungs; self.width = width }
    func swap(_ rungs: [String], icon: String, content: String) { self.rungs = rungs; self.icon = icon; self.content = content }
}

private struct NamedPair: View {
    @ObservedObject var names: Names
    var body: some View {
        HStack(spacing: 0) {
            RidingLadder(rungs: ["Trip"], size: 15, color: .white, icon: "trip", member: 0, content: RidingLayout.TRIP)
                .frame(width: 200, alignment: .leading)
            RidingLadder(rungs: names.rungs, size: 15, color: .white, icon: names.icon, member: 1, content: names.content)
                .frame(width: names.width, alignment: .leading)
            Spacer(minLength: 0)
        }
    }
}
