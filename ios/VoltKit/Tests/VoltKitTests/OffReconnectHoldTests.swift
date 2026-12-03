// Android's OffReconnectHoldTest, case for case (the RideAutoStopPolicy.seenOffWhileLinked part is
// RideAutoStopPolicyTests'). Synthetic ids only.

import XCTest
@testable import VoltKit

final class OffReconnectHoldTests: XCTestCase {
    func testWhichEndsPause() {
        XCTAssertTrue(OffReconnectHold.pauses(RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false), judged: true))
        XCTAssertTrue(OffReconnectHold.pauses(RideStore.stopAutoQuiet, judged: true), "The bare quiet token too")
        XCTAssertTrue(OffReconnectHold.pauses(RideStore.stopAutoParked, judged: true), "Lost while parked")
        XCTAssertTrue(OffReconnectHold.pauses(RideStore.switchedOffStopReason(), judged: true), "Switched off")
        XCTAssertFalse(OffReconnectHold.pauses(RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: true), judged: true),
                       "The phone's own Bluetooth off")
        XCTAssertFalse(OffReconnectHold.pauses(RideStore.stopAutoNoMotion, judged: true), "No motion while connected and on")
        XCTAssertFalse(OffReconnectHold.pauses(RideStore.stopCharging, judged: true), "A charge's end")
        XCTAssertFalse(OffReconnectHold.pauses("", judged: true) || OffReconnectHold.pauses(nil, judged: true), "The rider's own stop")
        XCTAssertFalse(OffReconnectHold.pauses(RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false), judged: false)
                       || OffReconnectHold.pauses(RideStore.stopAutoParked, judged: false), "A scooter that is never judged")
    }

    func testHoldAndRelease() {
        let h = OffReconnectHold()
        XCTAssertFalse(h.held("a") || h.held(nil))
        h.hold("a")
        XCTAssertTrue(h.held("a")); XCTAssertFalse(h.held("b"))
        h.hold(nil); h.hold("")
        XCTAssertFalse(h.held("") || h.held(nil), "No id, no hold")
        XCTAssertTrue(h.release("a")); XCTAssertFalse(h.held("a"))
        XCTAssertFalse(h.release("a"), "Releasing twice changes nothing")
        h.hold("a"); h.hold("b")
        XCTAssertTrue(h.releaseAll()); XCTAssertFalse(h.held("a") || h.held("b"))
        XCTAssertFalse(h.releaseAll())
    }

    func testOnlyWhenSeenOff() {
        let quiet = RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false)
        XCTAssertTrue(OffReconnectHold.pauses(quiet, judged: true, seenOff: true) && OffReconnectHold.pauses(RideStore.stopAutoParked, judged: true, seenOff: true))
        XCTAssertFalse(OffReconnectHold.pauses(quiet, judged: true, seenOff: false) || OffReconnectHold.pauses(RideStore.stopAutoParked, judged: true, seenOff: false),
                       "A link that dropped and never came back proves nothing")
        XCTAssertFalse(OffReconnectHold.pauses(quiet, judged: false, seenOff: true), "Never judged")
    }

    func testNeverWhileInSight() {
        let h = OffReconnectHold()
        h.hold("a")
        XCTAssertFalse(h.held("a", visible: true))
        XCTAssertTrue(h.held("a", visible: false))
    }

    func testClosesAttemptInFlight() {
        XCTAssertTrue(OffReconnectHold.closesAttempt(gattOpen: true, authenticated: false))
        XCTAssertFalse(OffReconnectHold.closesAttempt(gattOpen: true, authenticated: true))
        XCTAssertFalse(OffReconnectHold.closesAttempt(gattOpen: false, authenticated: false))
    }

    /// The Java test's FakeBle: BleController's link states as far as the hold touches them.
    private final class FakeBle {
        let hold = OffReconnectHold()
        var state = "READY", visible = true, gatt = true, authenticated = true, retryPending = false, scooterOn = false, attempts = 0
        func drop() {
            guard hold.held("a", visible: visible) else { return }
            switch OffReconnectHold.drop(gattOpen: gatt, authenticated: authenticated, waiting: state == "WAITING") {
            case .closeAttempt: gatt = false; authenticated = false; state = "DISCONNECTED"; retryPending = false
            case .stopWaiting: state = "DISCONNECTED"; retryPending = false
            case .none: break
            }
        }
        func lost() {
            gatt = false; authenticated = false
            if hold.held("a", visible: visible) { state = "DISCONNECTED"; retryPending = false } else { state = "WAITING"; retryPending = true }
        }
        func rideEnded(_ seenOff: Bool) {
            if OffReconnectHold.pauses(RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false), judged: true, seenOff: seenOff) { hold.hold("a"); drop() }
        }
        func leaveSight() { visible = false; drop() }
        func retryFires() {
            guard retryPending else { return }
            retryPending = false
            if hold.held("a", visible: visible) { drop(); return }
            attempt()
        }
        func attempt() { attempts += 1; gatt = true; authenticated = false; state = "CONNECTING" }
        func attemptCompletes() { guard gatt else { return }; if scooterOn { authenticated = true; state = "READY" } else { lost() } }
        func reopen() { visible = true; hold.releaseAll(); if state == "DISCONNECTED" { attempt() } }
    }

    func testTimelines() {
        XCTAssertEqual(OffReconnectHold.drop(gattOpen: true, authenticated: false, waiting: false), .closeAttempt)
        XCTAssertEqual(OffReconnectHold.drop(gattOpen: true, authenticated: true, waiting: false), .none)
        XCTAssertEqual(OffReconnectHold.drop(gattOpen: false, authenticated: false, waiting: true), .stopWaiting)
        XCTAssertEqual(OffReconnectHold.drop(gattOpen: false, authenticated: false, waiting: false), .none)
        // G: the ride ends in sight; Volt leaves; the retry is skipped; the scooter is switched on; reopening reconnects.
        var b = FakeBle()
        b.lost(); XCTAssertTrue(b.state == "WAITING" && b.retryPending)
        b.rideEnded(true); XCTAssertTrue(b.hold.held("a") && b.state == "WAITING")
        b.leaveSight(); XCTAssertTrue(b.state == "DISCONNECTED" && !b.retryPending)
        b.retryFires(); XCTAssertTrue(b.state == "DISCONNECTED" && b.attempts == 0)
        b.scooterOn = true; b.reopen(); b.attemptCompletes()
        XCTAssertTrue(b.attempts == 1 && b.state == "READY" && !b.hold.held("a"))
        // G': the retry fires after leaving sight while still pending: it ends disconnected.
        b = FakeBle(); b.lost(); b.rideEnded(true); b.visible = false; b.retryFires()
        XCTAssertTrue(b.state == "DISCONNECTED" && b.attempts == 0)
        b.reopen(); XCTAssertEqual(b.attempts, 1)
        // H: an attempt started on screen is still connecting when Volt leaves: closed, nothing reconnects.
        b = FakeBle(); b.lost(); b.rideEnded(true); b.retryFires()
        XCTAssertTrue(b.state == "CONNECTING" && b.attempts == 1)
        b.scooterOn = true; b.leaveSight(); b.attemptCompletes()
        XCTAssertTrue(b.state == "DISCONNECTED" && !b.authenticated)
        // I: a power-cycle with Volt in front reconnects.
        b = FakeBle(); b.lost(); b.rideEnded(true); b.scooterOn = true; b.retryFires(); b.attemptCompletes()
        XCTAssertEqual(b.state, "READY")
        // C: the walk-away sets no hold.
        b = FakeBle(); b.visible = false; b.lost(); b.rideEnded(false); b.scooterOn = true; b.retryFires(); b.attemptCompletes()
        XCTAssertTrue(b.state == "READY" && !b.hold.held("a"))
    }
}
