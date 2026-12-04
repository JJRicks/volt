// DiscoveryCoordinatorTest, ported: fixed read order, one read at a time, per-class attempts, late and rejected replies,
// interruption and time bounds, passive reports, only known reads under random replies, and queued transmission.
import XCTest
@testable import VoltKit

final class DiscoveryCoordinatorTests: XCTestCase {
    static let T0: Int64 = 50_000
    typealias D = DiscoveryCoordinator

    @discardableResult
    func transmit(_ d: D, _ now: Int64) -> Int? {
        let cmd = d.nextRead(now)
        if let cmd { XCTAssertTrue(d.transmitted(cmd, now), "Reserved request could not transmit") }
        return cmd
    }
    /// Runs a check where every read answers immediately; returns the opcodes it sent.
    func run(_ d: D, silent: Set<Int>, step: Int64) -> [Int] {
        var sent: [Int] = []
        var t = Self.T0
        while !d.finished(t) && t < Self.T0 + 60_000 {
            if let cmd = transmit(d, t) {
                sent.append(cmd)
                if !silent.contains(cmd) { d.onFrame(cmd, 0, cmd == 0x70 ? 43 : cmd == 0x74 ? 17 : 8, t + 20) }
            }
            t += step
        }
        return sent
    }
    func read(_ d: D, _ cmd: Int) -> D.Read { d.reads.first { $0.cmd == cmd }! }

    func testOrder() {
        let d = D(startMs: Self.T0)
        let sent = run(d, silent: [], step: 100)
        XCTAssertEqual(sent, [0x74, 0x70, 0x73, 0x72, 0x76, 0x7b, 0x71, 0x75, 0x79], "Fixed order")
        for r in d.reads { XCTAssertTrue(r.outcome == .READ_SUPPORTED && r.attempts == 1 && !r.late, "Answered \(r)") }
        XCTAssertTrue(read(d, 0x70).length == 43 && read(d, 0x70).status == 0 && read(d, 0x70).firstMs >= Self.T0)
        XCTAssertEqual(D.ORDER, [0x74, 0x70, 0x73, 0x72, 0x76, 0x7b, 0x71, 0x75, 0x79])
        XCTAssertTrue(read(d, 0x74).cls == .core && read(d, 0x72).cls == .optional && read(d, 0x75).cls == .probe, "Classes")
    }

    func testOneOutstanding() {
        let d = D(startMs: Self.T0)
        XCTAssertEqual(transmit(d, Self.T0), 0x74)
        for t in stride(from: Self.T0 + 1, to: Self.T0 + 2500, by: 50) { XCTAssertNil(transmit(d, t), "Nothing else while one is outstanding") }
        d.onFrame(0x74, 0, 17, Self.T0 + 100)
        XCTAssertNil(transmit(d, Self.T0 + 299), "300 ms spacing")
        XCTAssertEqual(transmit(d, Self.T0 + 300), 0x70)
        XCTAssertEqual(d.current, 0x70)
    }

    func testAttempts() {
        // Every read silent: core 3, optional 2, probe 1 attempts, each 2.5 s; the 30 s cap ends it.
        let d = D(startMs: Self.T0)
        let sent = run(d, silent: Set(D.ORDER), step: 100)
        XCTAssertEqual(Array(sent[0..<9]), [0x74, 0x74, 0x74, 0x70, 0x70, 0x70, 0x73, 0x73, 0x73], "Core reads retried three times")
        XCTAssertEqual(Array(sent[9..<11]), [0x72, 0x72], "Optional read retried twice")
        XCTAssertTrue(read(d, 0x74).outcome == .NO_RESPONSE && read(d, 0x74).attempts == 3)
        XCTAssertTrue(read(d, 0x72).outcome == .NO_RESPONSE && read(d, 0x72).attempts == 2)
        XCTAssertTrue(read(d, 0x79).outcome == .INTERRUPTED && read(d, 0x79).attempts == 0, "Never tried before the cap: interrupted")
        XCTAssertFalse(d.interrupted, "Cap is not an owner interruption")
        let p = D(startMs: Self.T0)
        let probes: Set<Int> = [0x71, 0x75, 0x79]
        let s2 = run(p, silent: probes, step: 100)
        XCTAssertEqual(s2.filter { probes.contains($0) }.count, 3, "Each probe once")
        for c in probes { XCTAssertTrue(read(p, c).outcome == .NO_RESPONSE && read(p, c).attempts == 1, "Probe silent once") }
    }

    func testLate() {
        let d = D(startMs: Self.T0)
        transmit(d, Self.T0)
        XCTAssertEqual(transmit(d, Self.T0 + 2500), 0x74, "Retry after timeout")
        d.onFrame(0x74, 0, 17, Self.T0 + 2550)
        XCTAssertTrue(read(d, 0x74).outcome == .READ_SUPPORTED && !read(d, 0x74).late && read(d, 0x74).attempts == 2, "A prompt reply to a retry is not late")
        let l = D(startMs: Self.T0)
        transmit(l, Self.T0)
        l.onFrame(0x74, 0, 17, Self.T0 + 2600)
        XCTAssertTrue(read(l, 0x74).outcome == .READ_SUPPORTED && read(l, 0x74).late && read(l, 0x74).attempts == 1, "Reply after a timeout is supported and late")
        let p = D(startMs: Self.T0)
        var t = Self.T0
        for _ in [0x74, 0x70, 0x73, 0x72, 0x76, 0x7b] {
            var cmd: Int?
            while true { cmd = transmit(p, t); if cmd != nil { break }; t += 50 }
            p.onFrame(cmd!, 0, cmd == 0x70 ? 13 : cmd == 0x74 ? 17 : 4, t)
        }
        var probe: Int?
        while true { probe = transmit(p, t); if probe != nil { break }; t += 50 }
        XCTAssertEqual(probe, 0x71)
        t += 2500
        var next: Int?
        while true { next = transmit(p, t); if next != nil { break }; t += 50 }
        XCTAssertEqual(next, 0x75, "Moved on after probe silence")
        XCTAssertEqual(read(p, 0x71).outcome, .NO_RESPONSE)
        p.onFrame(0x71, 0, 4, t + 10)
        XCTAssertTrue(read(p, 0x71).outcome == .READ_SUPPORTED && read(p, 0x71).late, "Late probe reply still proves the read")
        XCTAssertEqual(p.current, 0x75, "Late reply does not clear the current read")
    }

    func testRejected() {
        let d = D(startMs: Self.T0)
        transmit(d, Self.T0)
        d.onFrame(0x74, 3, 0, Self.T0 + 40)
        XCTAssertTrue(read(d, 0x74).outcome == .REJECTED && read(d, 0x74).status == 3 && read(d, 0x74).attempts == 1)
        XCTAssertEqual(transmit(d, Self.T0 + 340), 0x70, "Rejected read is not retried")
        d.onFrame(0x74, 0, 17, Self.T0 + 400)
        XCTAssertEqual(read(d, 0x74).outcome, .REJECTED, "A later success does not overwrite a rejection")
    }

    func testDuplicates() {
        let d = D(startMs: Self.T0)
        transmit(d, Self.T0)
        d.onFrame(0x74, 0, 17, Self.T0 + 10); d.onFrame(0x74, 4, 9, Self.T0 + 20); d.onFrame(0x74, 0, 3, Self.T0 + 30)
        let r = read(d, 0x74)
        XCTAssertTrue(r.outcome == .READ_SUPPORTED && r.length == 17 && r.firstMs == Self.T0 + 10 && r.status == 0, "Duplicate notification counted once")
        d.onFrame(0x76, 0, 16, Self.T0 + 40)
        XCTAssertEqual(read(d, 0x76).outcome, .PENDING, "An unrequested reply is ignored")
        d.onFrame(0x7a, 0, 5, Self.T0 + 50); d.onFrame(0x63, 0, 1, Self.T0 + 50)
        for x in d.reads { XCTAssertTrue(x.cmd != 0x7a && x.cmd != 0x63, "No PIN rows") }
    }

    func testMalformed() {
        let d = D(startMs: Self.T0)
        transmit(d, Self.T0); d.onFrame(0x74, 0, 16, Self.T0 + 10)
        XCTAssertEqual(read(d, 0x74).outcome, .MALFORMED, "Short serial reply is malformed")
        transmit(d, Self.T0 + 300); d.onFrame(0x70, 0, 12, Self.T0 + 310)
        XCTAssertEqual(read(d, 0x70).outcome, .MALFORMED, "Short status reply is malformed")
        transmit(d, Self.T0 + 600); d.onFrame(0x73, 0, 0, Self.T0 + 610)
        XCTAssertTrue(read(d, 0x73).outcome == .EMPTY_REPLY && read(d, 0x73).length == 0 && read(d, 0x73).status == 0, "Zero length is an ACK")
        transmit(d, Self.T0 + 900); d.onFrame(0x72, 0, 0, Self.T0 + 910)
        XCTAssertEqual(read(d, 0x72).outcome, .EMPTY_REPLY)
        let other = D(startMs: Self.T0, fullStatus: false)
        transmit(other, Self.T0); other.onFrame(0x74, 0, 17, Self.T0 + 10)
        transmit(other, Self.T0 + 300); other.onFrame(0x70, 0, 10, Self.T0 + 310)
        XCTAssertTrue(read(other, 0x70).outcome == .READ_SUPPORTED && read(other, 0x70).length == 10, "A ten-byte settings read is supported on another model")
        let tiny = D(startMs: Self.T0, fullStatus: false)
        transmit(tiny, Self.T0); tiny.onFrame(0x74, 0, 17, Self.T0 + 10)
        transmit(tiny, Self.T0 + 300); tiny.onFrame(0x70, 0, 2, Self.T0 + 310)
        XCTAssertEqual(read(tiny, 0x70).outcome, .MALFORMED, "A settings read without the lock byte stays malformed")
        let ut5 = D(startMs: Self.T0, fullStatus: true)
        transmit(ut5, Self.T0); ut5.onFrame(0x74, 0, 17, Self.T0 + 10)
        transmit(ut5, Self.T0 + 300); ut5.onFrame(0x70, 0, 10, Self.T0 + 310)
        XCTAssertEqual(read(ut5, 0x70).outcome, .MALFORMED, "The UT5 MAX keeps its full settings minimum")
    }

    func testInterruption() {
        for stop in 0...D.ORDER.count {
            let d = D(startMs: Self.T0)
            var t = Self.T0, answered = 0
            while answered < stop {
                if let cmd = transmit(d, t) { d.onFrame(cmd, 0, cmd == 0x70 ? 13 : cmd == 0x74 ? 17 : 4, t + 5); answered += 1 }
                t += 100
            }
            if stop < D.ORDER.count { while transmit(d, t) == nil { t += 100 } }
            d.onDisconnect(t + 10)
            XCTAssertTrue(d.finished(t + 10) && d.interrupted && transmit(d, t + 5000) == nil, "Disconnect ends the check at read \(stop)")
            for (i, r) in d.reads.enumerated() {
                XCTAssertEqual(r.outcome, i < stop ? .READ_SUPPORTED : .INTERRUPTED, "Outcome after disconnect at \(stop): \(r)")
            }
            d.onFrame(0x79, 0, 2, t + 20)
            XCTAssertTrue(read(d, 0x79).outcome != .READ_SUPPORTED || stop > 8, "No updates after the check ended")
        }
        let d = D(startMs: Self.T0)
        transmit(d, Self.T0); d.interrupt(Self.T0 + 10)
        XCTAssertTrue(read(d, 0x74).outcome == .INTERRUPTED && d.interrupted, "Owner stop interrupts")
    }

    func testTiming() {
        let d = D(startMs: Self.T0)
        var t = Self.T0
        for _ in 0..<9 {
            var cmd: Int?
            while true { cmd = transmit(d, t); if cmd != nil { break }; t += 100 }
            d.onFrame(cmd!, 0, cmd == 0x70 ? 13 : cmd == 0x74 ? 17 : 4, t + 5)
        }
        XCTAssertTrue(t < Self.T0 + 10_000 && !d.finished(t + 10), "All answered but the passive window is still open")
        XCTAssertTrue(!d.finished(Self.T0 + 9999) && d.finished(Self.T0 + 10_000), "Finishes when the 10 s window elapses")
        XCTAssertNil(transmit(d, Self.T0 + 10_001), "Nothing after finishing")
        let capped = D(startMs: Self.T0)
        transmit(capped, Self.T0)
        XCTAssertFalse(capped.finished(Self.T0 + 29_999))
        XCTAssertTrue(capped.finished(Self.T0 + 30_000), "Hard cap at 30 s")
        for r in capped.reads { XCTAssertTrue(r.resolved, "Every read resolved at the cap") }
        XCTAssertTrue(D.maxAttempts(.core) == 3 && D.maxAttempts(.optional) == 2 && D.maxAttempts(.probe) == 1)
    }

    func testPassive() {
        let d = D(startMs: Self.T0)
        d.onFrame(0x90, 0, 18, Self.T0 + 100); d.onFrame(0x90, 0, 9, Self.T0 + 200); d.onFrame(0x92, 0, 16, Self.T0 + 300)
        XCTAssertEqual(d.passive.count, 3)
        for p in d.passive {
            if p.cmd == 0x90 { XCTAssertTrue(p.outcome == .READ_SUPPORTED && p.length == 18, "First 0x90 length kept") }
            else if p.cmd == 0x91 { XCTAssertTrue(p.outcome == .PENDING && p.length == -1, "0x91 not seen stays unknown") }
            else { XCTAssertTrue(p.outcome == .READ_SUPPORTED && p.length == 16) }
        }
        for r in d.reads { XCTAssertEqual(r.outcome, .PENDING, "Passive reports never resolve reads") }
    }

    /// The emitted command set is a subset of the known reads, under every reply pattern (Java's Random(7) stream is
    /// replaced by a seeded generator of our own: the property, not the sequence, is what's checked).
    func testZeroWrites() {
        let allowed: Set<Int> = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7b]
        var seed: UInt64 = 7
        func next(_ bound: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(bound)) }
        for _ in 0..<400 {
            let d = D(startMs: Self.T0)
            var t = Self.T0
            while !d.finished(t) && t < Self.T0 + 40_000 {
                if let cmd = transmit(d, t) {
                    XCTAssertTrue(allowed.contains(cmd), "Only known reads: \(cmd)")
                    let roll = next(4)
                    if roll == 0 { d.onFrame(cmd, 0, next(60), t + Int64(next(3000))) }
                    else if roll == 1 { d.onFrame(cmd, 1 + next(9), 0, t + 5) }
                }
                if next(50) == 0 { d.onFrame(0x90 + next(3), 0, next(30), t) }
                if next(800) == 0 { d.onDisconnect(t) }
                t += Int64(next(400) + 1)
            }
            XCTAssertTrue(d.finished(Self.T0 + 40_000), "Every run ends by the cap")
        }
        for c in D.ORDER { XCTAssertTrue(c != 0x7a && c != 0x30 && c != 0x31 && c < 0x80 && c >= 0x70, "ORDER has only reads") }
    }

    func testQueuedTransmission() {
        let d = D(startMs: Self.T0)
        let cmd = d.nextRead(Self.T0)!
        for t in stride(from: Self.T0, to: Self.T0 + 8000, by: 100) {
            XCTAssertNil(d.nextRead(t), "A queued request is not retried")
            XCTAssertEqual(read(d, cmd).attempts, 0, "Queue time is not an attempt")
        }
        d.onFrame(cmd, 0, 17, Self.T0 + 1000)
        XCTAssertEqual(read(d, cmd).outcome, .PENDING, "Unsent request ignores older replies")
        XCTAssertTrue(d.transmitted(cmd, Self.T0 + 8000))
        d.onFrame(cmd, 0, 17, Self.T0 + 8040)
        XCTAssertTrue(read(d, cmd).outcome == .READ_SUPPORTED && !read(d, cmd).late && read(d, cmd).attempts == 1, "Timeout starts at transmission")
        XCTAssertNil(d.nextRead(Self.T0 + 8299), "Spacing starts at transmission")
        XCTAssertEqual(d.nextRead(Self.T0 + 8300), 0x70)
        XCTAssertTrue(d.finished(Self.T0 + 30_000), "Queue cannot defeat hard cap")
        XCTAssertTrue(read(d, 0x70).attempts == 0 && read(d, 0x70).outcome == .INTERRUPTED, "Queued but unsent is interrupted, not no response")
        XCTAssertFalse(d.transmitted(0x70, Self.T0 + 30_001), "Expired queued work must not transmit")
        let nearCap = D(startMs: Self.T0)
        _ = nearCap.nextRead(Self.T0)
        XCTAssertTrue(nearCap.transmitted(0x74, Self.T0 + 29_900) && nearCap.finished(Self.T0 + 30_000))
        XCTAssertEqual(read(nearCap, 0x74).outcome, .INTERRUPTED, "Truncated response window is not evidence of silence")
        let retry = D(startMs: Self.T0)
        transmit(retry, Self.T0)
        XCTAssertEqual(retry.nextRead(Self.T0 + 2500), 0x74, "Reserve retry")
        retry.onFrame(0x74, 0, 17, Self.T0 + 2600)
        XCTAssertTrue(read(retry, 0x74).attempts == 1 && read(retry, 0x74).late)
        XCTAssertFalse(retry.transmitted(0x74, Self.T0 + 3000), "Retire retry satisfied before transmission")
        let stopped = D(startMs: Self.T0)
        _ = stopped.nextRead(Self.T0)
        stopped.interrupt(Self.T0 + 1)
        XCTAssertTrue(!stopped.transmitted(0x74, Self.T0 + 2) && read(stopped, 0x74).attempts == 0, "Stopped work cannot transmit")
    }
}
