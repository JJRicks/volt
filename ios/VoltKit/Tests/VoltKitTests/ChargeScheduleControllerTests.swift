// Port of tests/ChargeScheduleControllerTest.java, case for case, translated mechanically from the Java (its Rig, its
// helpers and its checks keep their names and order) so a reviewer can read the two side by side. Not ported: the last
// part of the Java journal() test, which reads Android's diagnostics file (ChargeEvidence), not ported to the iPhone.
import Foundation
import XCTest
@testable import VoltKit

/// Java's ArrayList, as the Java test uses it (a shared, mutable list).
final class JList<T> {
    var items: [T] = []
    init() {}
    func add(_ x: T) { items.append(x) }
    var adder: (T) -> Void { { [unowned self] in self.items.append($0) } }
    func get(_ i: Int) -> T { items[i] }
    func size() -> Int { items.count }
    func isEmpty() -> Bool { items.isEmpty }
    func clear() { items.removeAll() }
    func subList(_ a: Int, _ b: Int) -> JSub<T> { JSub(self, a, b) }
}
/// Java's subList: a view of a range that can be compared or cleared from its list.
final class JSub<T> {
    let parent: JList<T>, a: Int, b: Int
    init(_ parent: JList<T>, _ a: Int, _ b: Int) { self.parent = parent; self.a = a; self.b = b }
    func clear() { parent.items.removeSubrange(a..<b) }
}
extension JSub where T: Equatable { func equals(_ o: [T]) -> Bool { Array(parent.items[a..<b]) == o } }
extension Array { var length: Int { count } }
extension JList: CustomStringConvertible { var description: String { "\(items)" } }
extension JList where T: Equatable {
    func equals(_ other: [T]) -> Bool { items == other }
    func contains(_ x: T) -> Bool { items.contains(x) }
}
final class JMap {
    var items: [String: String] = [:]
    func get(_ k: String) -> String? { items[k] }
    func put(_ k: String, _ v: String?) { items[k] = v }
    func containsKey(_ k: String) -> Bool { items[k] != nil }
    func isEmpty() -> Bool { items.isEmpty }
}
extension String {
    func equals(_ o: String?) -> Bool { self == o }
    func startsWith(_ p: String) -> Bool { hasPrefix(p) }
    func replace(_ a: String, _ b: String) -> String { replacingOccurrences(of: a, with: b) }
    var length: Int { count }
}
extension Optional where Wrapped == String {
    func equals(_ o: String?) -> Bool { self == o }
    func startsWith(_ p: String) -> Bool { self!.hasPrefix(p) }
    func contains(_ p: String) -> Bool { self!.contains(p) }
    func components(separatedBy s: String) -> [String] { self!.components(separatedBy: s) }
}

private func isoTime(_ iso: String) -> Int64 { Int64(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 * 1000) }
private func tz(_ id: String) -> TimeZone { TimeZone(identifier: id)! }
private func jplan(_ now: Int64, _ minute: Int, _ est: Double, _ zone: TimeZone, _ whole: Bool) -> ChargeScheduleController.Plan { try! ChargeScheduleController.plan(now, minute, est, zone, whole) }
private func jnext(_ now: Int64, _ minute: Int, _ zone: TimeZone) -> Int64 { try! ChargeScheduleController.nextOccurrence(now, minute, zone) }
/// An older schema's record: the leading fields of the current encoding under that version.
private func legacyRecord(_ encoded: String?, _ fields: Int, _ version: String) -> String {
    var v = encoded!.components(separatedBy: "|"); v[0] = version; return v.prefix(fields).joined(separator: "|")
}
extension ChargeScheduleController {
    func setDoneEnabled(_ e: Bool, _ c: @escaping (String?) -> Void, _ heard: @escaping (Int64) -> Void) { setDoneEnabled(e, c, confirmed: heard) }
    func setDoneTime(_ h: Int, _ m: Int, _ c: @escaping (String?) -> Void, _ heard: @escaping (Int64) -> Void) { setDoneTime(h, m, c, confirmed: heard) }
    func setManualEnabled(_ e: Bool, _ c: @escaping (String?) -> Void, _ heard: @escaping (Int64) -> Void) { setManualEnabled(e, c, confirmed: heard) }
    func setManualStart(_ w: Int64, _ c: @escaping (String?) -> Void, _ heard: @escaping (Int64) -> Void) { setManualStart(w, c, confirmed: heard) }
}

final class ChargeScheduleControllerTests: XCTestCase {
    var checks = 0
    func check(_ condition: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        checks += 1; XCTAssertTrue(condition, message, file: file, line: line)
    }

    /// Java's Rig: the store and the driver, one write pending at a time.
    final class RigImpl: ChargeScheduleController.Store, ChargeScheduleController.Driver {
        let saved = JMap()
        let writes = JList<String>()
        var c = ChargeScheduleController.Context()
        let results = JList<String?>()
        var controller: ChargeScheduleController!
        var callback: ((Bool) -> Void)?
        var sentTime: Int64 = 0
        var sentOffset: Int64 = 0
        unowned let test: ChargeScheduleControllerTests
        init(_ test: ChargeScheduleControllerTests) {
            self.test = test
            c.scope = "owner-A"; c.ready = true; c.generation = 1; c.now = isoTime("2026-10-20T05:00:00Z"); c.zone = tz("America/Boise"); c.charging = 1
            c.enabled = 0; c.soc = 79; c.target = 100; c.estimateMinutes = 90; c.sampleMs = 100_000
            controller = ChargeScheduleController(self, self)
        }
        func read(_ key: String) -> String? { saved.get(key) }
        func write(_ key: String, _ value: String) { saved.put(key, value) }
        func context() -> ChargeScheduleController.Context { c }
        func clock(_ result: @escaping (Bool) -> Void) { test.check(callback == nil, "one pending write"); writes.add("clock"); callback = result }
        func time(_ wall: Int64, _ offset: Int, _ result: @escaping (Bool) -> Void) {
            test.check(callback == nil, "one pending time"); writes.add("time"); sentTime = wall; sentOffset = Int64(offset); callback = result
        }
        /// Java's Driver default: a driver that can't tell runs sent first.
        func time(_ wall: Int64, _ offset: Int, sent: @escaping () -> Void, _ result: @escaping (Bool) -> Void) { sent(); time(wall, offset, result) }
        func enabled(_ enabled: Bool, _ result: @escaping (Bool) -> Void) { test.check(callback == nil, "one pending enable"); writes.add(enabled ? "on" : "off"); callback = result }
        func reply(_ success: Bool) { let done = callback!; callback = nil; done(success) }
        func enable() { controller.setDoneEnabled(true, results.adder) }
        func arm() {
            enable(); test.check(writes.equals(["clock"]), "clock first"); reply(true)
            test.check(writes.size() == 2 && writes.get(1) == "time", "time second"); c.wireStart = sentTime / 1000 + sentOffset; reply(true)
            test.check(writes.get(2) == "on", "enable last"); c.enabled = 1; c.charging = 0; reply(true)
            test.check(results.size() == 1 && results.get(0) == nil, "confirmed success")
        }
        func advance(_ ms: Int64) { c.now += ms; c.sampleMs += ms }
        func recreate() { controller = ChargeScheduleController(self, self) }
    }
    func Rig() -> RigImpl { RigImpl(self) }

    func testControllerCases() {
        planner(); transactions(); reconciliation(); gating(); startupEstimateGuard(); doneByConfirmation(); persistence(); preferences(); restoration()
        externalManualEdits(); connectedPlanEdits(); missedStarts(); scheduleTests(); linkedNotReady(); staleSettings(); startSeenStale()
        print("ChargeScheduleControllerTests: \(checks) checks")
        XCTAssertGreaterThan(checks, 500)
    }

    func doneByConfirmation() {
        var heard: JList<Int64> = JList();
        var on = Rig();on.controller.setDoneEnabled(true,on.results.adder,heard.adder);
        check(heard.isEmpty(),"nothing heard before the clock write");on.reply(true);check(heard.isEmpty(),"nothing heard before the time write");
        on.c.wireStart=on.sentTime/1000+on.sentOffset;on.reply(true);check(heard.isEmpty(),"time ack alone is not a confirmed enable");
        on.c.enabled=1;on.reply(true);
        check(heard.size() == 1 && heard.get(0) == on.sentTime && on.results.get(0) == nil,"confirmed enable heard once, with the saved start");
        check(on.controller.view().doneByEnabled && on.controller.view().startWallMs == heard.get(0),"the heard start is the plan the view shows");
        heard.clear();
        // A confirmed edit while active sends a new start.
        on.controller.setDoneTime(9,0,on.results.adder,heard.adder);on.reply(true);on.c.wireStart=on.sentTime/1000+on.sentOffset;on.reply(true);check(heard.isEmpty(),"edit waits for confirmation");on.c.enabled=1;on.reply(true);
        check(heard.size() == 1 && heard.get(0) == on.sentTime && on.controller.view().doneByEnabled,"confirmed active edit heard once with the new start");
        // Each step of a failed enable.
        for fail in 0..<(3) {var r = Rig();heard.clear();r.controller.setDoneEnabled(true,r.results.adder,heard.adder);
            for step in 0...(fail) {r.reply(step != fail);}
            check(heard.isEmpty() && !r.controller.view().doneByEnabled && r.results.get(0) != nil,"unconfirmed step \(fail) is not heard");}
        // A limit changed while the switch was being confirmed keeps the time but drops the plan :  no claim.
        var limit = Rig();heard.clear();limit.controller.setDoneEnabled(true,limit.results.adder,heard.adder);limit.reply(true);limit.reply(true);limit.c.target=80;limit.reply(true);
        check(heard.isEmpty() && limit.results.get(0) != nil,"changed limit after ACK is not heard");
        // A dropped connection before the switch confirmed.
        var dropped = Rig();heard.clear();dropped.controller.setDoneEnabled(true,dropped.results.adder,heard.adder);dropped.reply(true);dropped.reply(true);dropped.c.generation += 1;dropped.controller.observe();
        check(heard.isEmpty() && !dropped.controller.view().doneByEnabled,"interrupted enable is not heard");
        // Not enough time to wait :  Volt turns the schedule off and charges now, so no start was saved.
        var now = Rig();now.c.now=isoTime("2026-10-20T13:50:00Z");heard.clear();now.controller.setDoneEnabled(true,now.results.adder,heard.adder);now.reply(true);
        check(heard.isEmpty() && now.results.get(0) != nil && !now.controller.view().doneByEnabled,"charging now is never heard");
        // A saved preference while off and an edit while offline do not reach the scooter.
        var pref = Rig();heard.clear();pref.controller.setDoneTime(7,30,pref.results.adder,heard.adder);check(heard.isEmpty() && pref.results.get(0) == nil && pref.writes.isEmpty(),"preference edit is not heard");
        // Measuring arms through the listener-free call, which has nothing to hear it.
        var measured = Rig();heard.clear();measured.controller.setDoneEnabled(true,measured.results.adder);measured.reply(true);measured.reply(true);measured.reply(true);
        check(heard.isEmpty() && measured.controller.view().doneByEnabled,"no listener, no message");
        startPassedInFlight();manualConfirmation();reassuranceNeedsLiveOn();reassuranceRetires();
    }
    /** A start that passes while the ON confirmation is in flight proves nothing about the scooter having taken it in time. */
    func startPassedInFlight() {
        var heard: JList<Int64> = JList();
        var late = Rig();late.controller.setDoneEnabled(true,late.results.adder,heard.adder);late.reply(true);late.c.wireStart=late.sentTime/1000+late.sentOffset;late.reply(true);
        check(late.writes.get(2).equals("on"),"the start was still ahead when ON was sent");
        late.c.now=late.sentTime+2_000;late.c.enabled=1;late.reply(true);
        check(heard.isEmpty(),"a start that passed during the ON confirmation is not reassured");
        check(late.results.get(0) == nil && late.controller.view().doneByEnabled && late.controller.view().startWallMs == late.sentTime,"the confirmed plan stays tracked so a missed start can still be caught");
        var exact = Rig();exact.controller.setDoneEnabled(true,exact.results.adder,heard.adder);exact.reply(true);exact.c.wireStart=exact.sentTime/1000+exact.sentOffset;exact.reply(true);
        exact.c.now=exact.sentTime;exact.c.enabled=1;exact.reply(true);
        check(heard.isEmpty(),"a confirmation landing on the start instant is not reassured");
        var ontime = Rig();ontime.controller.setDoneEnabled(true,ontime.results.adder,heard.adder);ontime.reply(true);ontime.c.wireStart=ontime.sentTime/1000+ontime.sentOffset;ontime.reply(true);
        ontime.c.now=ontime.sentTime-1_000;ontime.c.enabled=1;ontime.reply(true);
        check(heard.size() == 1 && heard.get(0) == ontime.sentTime,"a confirmation arriving in time is reassured");
    }
    func confirmWrites(_ r: RigImpl) {r.reply(true);r.c.wireStart=r.sentTime/1000+r.sentOffset;r.reply(true);r.c.enabled=1;r.reply(true);}
    /** Manual Scheduled charging hears the same confirmed start, never for a test, turning off, or a start that passed in flight. */
    func manualConfirmation() {
        var heard: JList<Int64> = JList();var first: Int64 = isoTime("2026-10-20T09:00:00Z");var second: Int64 = isoTime("2026-10-20T10:00:00Z");
        var r = Rig();r.c.wireStart=first/1000-6*3600;r.controller.setManualEnabled(true,r.results.adder,heard.adder);
        check(heard.isEmpty(),"manual enable waits for confirmation");
        for fail in 0..<(3) {var f = Rig();f.c.wireStart=first/1000-6*3600;var none: JList<Int64> = JList();f.controller.setManualEnabled(true,f.results.adder,none.adder);
            for step in 0...(fail) {f.reply(step != fail);}
            check(none.isEmpty() && f.results.get(0) != nil,"unconfirmed manual step \(fail) is not heard");}
        confirmWrites(r);
        check(heard.size() == 1 && heard.get(0) == r.sentTime && r.controller.view().manualEnabled && r.results.get(0) == nil,"confirmed manual enable heard with the saved start");
        heard.clear();r.controller.setManualStart(second,r.results.adder,heard.adder);r.reply(true);check(heard.isEmpty(),"manual edit waits for the time confirmation");r.c.wireStart=second/1000-6*3600;r.reply(true);
        check(heard.size() == 1 && heard.get(0) == second,"confirmed manual edit heard with its start");
        heard.clear();r.controller.setManualEnabled(false,r.results.adder,heard.adder);r.c.enabled=0;r.reply(true);
        check(heard.isEmpty() && !r.controller.view().manualEnabled,"turning manual off is never heard");
        var off = Rig();off.c.enabled=0;off.controller.setManualStart(second,off.results.adder,heard.adder);off.reply(true);off.c.wireStart=second/1000-6*3600;off.reply(true);
        check(heard.isEmpty() && !off.controller.view().manualEnabled && off.results.get(0) == nil,"a time edit while off is not heard: the scooter will not act on it");
        var late = Rig();late.c.wireStart=first/1000-6*3600;late.controller.setManualEnabled(true,late.results.adder,heard.adder);late.reply(true);late.c.wireStart=late.sentTime/1000+late.sentOffset;late.reply(true);
        late.c.now=late.sentTime+2_000;late.c.enabled=1;late.reply(true);
        check(heard.isEmpty() && late.controller.view().manualEnabled,"a manual start that passed during the ON confirmation is not heard");
        var test = Rig();test.c.wireStart=first/1000-6*3600;check(test.controller.startTest({ _ in }) == nil,"test starts");test.reply(true);test.c.wireStart=test.sentTime/1000+test.sentOffset;test.reply(true);test.c.enabled=1;test.reply(true);
        check(heard.isEmpty() && test.controller.testing(),"Test scheduled charging has no listener to hear");
    }
    /** A rig with confirmed manual Scheduled charging on, so the remembered plan says on whatever the scooter reads next. */
    @discardableResult func manualOn(_ heard: JList<Int64>, _ first: Int64) -> RigImpl {var r = Rig();r.c.wireStart=first/1000-6*3600;r.controller.setManualEnabled(true,r.results.adder,heard.adder);confirmWrites(r);check(heard.size() == 1 && r.controller.view().manualEnabled,"manual armed");heard.clear();return r;}
    /** A time edit writes no ON, so only a live reading of the switch can back the message; a reliable OFF retires one already out. */
    func reassuranceNeedsLiveOn() {
        var heard: JList<Int64> = JList();var first: Int64 = isoTime("2026-10-20T09:00:00Z");var second: Int64 = isoTime("2026-10-20T10:00:00Z");var secondWire: Int64 = second/1000-6*3600;
        var before = manualOn(heard,first);before.c.enabled=0;check(before.controller.view().manualEnabled,"the remembered plan still says on over a zero");
        before.controller.setManualStart(second,before.results.adder,heard.adder);before.reply(true);before.c.wireStart=secondWire;before.reply(true);
        check(heard.isEmpty() && before.results.get(1) == nil,"OFF before the edit: saved, but no reassurance");
        check(!before.controller.startStillPlanned("owner-A",second),"OFF before the edit: nothing claims the new start");
        var during = manualOn(heard,first);during.controller.setManualStart(second,during.results.adder,heard.adder);during.reply(true);during.c.wireStart=secondWire;during.c.enabled=0;during.reply(true);
        check(heard.isEmpty() && !during.controller.startStillPlanned("owner-A",second),"OFF while the time was confirming: no reassurance");
        var on = manualOn(heard,first);on.controller.setManualStart(second,on.results.adder,heard.adder);on.reply(true);on.c.wireStart=secondWire;on.reply(true);
        check(heard.size() == 1 && heard.get(0) == second && on.controller.startStillPlanned("owner-A",second),"confirmed ON: the new start is heard and holds");heard.clear();
        var unknown = manualOn(heard,first);unknown.controller.setManualStart(second,unknown.results.adder,heard.adder);unknown.reply(true);unknown.c.wireStart=secondWire;unknown.c.enabled=nil;unknown.reply(true);
        check(heard.isEmpty(),"no reading of the switch: silence");
        var odd = manualOn(heard,first);odd.controller.setManualStart(second,odd.results.adder,heard.adder);odd.reply(true);odd.c.wireStart=secondWire;odd.c.enabled=2;odd.reply(true);
        check(heard.isEmpty(),"an out-of-range switch reading: silence");
        var unchanged = manualOn(heard,first);var writes: Int = unchanged.writes.size();unchanged.c.enabled=0;unchanged.controller.setManualStart(second,unchanged.results.adder,heard.adder);unchanged.reply(true);unchanged.c.wireStart=secondWire;unchanged.reply(true);
        check(unchanged.writes.subList(writes,unchanged.writes.size()).equals(["clock","time"]),"Volt never turns the schedule on for the rider");
        // A claim already out :  retired by a reliable OFF, kept through what a reboot can look like.
        var posted = manualOn(heard,first);var start: Int64 = first;posted.c.enabled=0;
        check(!posted.controller.startStillPlanned("owner-A",start),"a reliable OFF beside the saved time retires a posted claim");
        check(posted.controller.startStillPlanned("owner-B",start+1),"another scooter's OFF says nothing about this claim");
        var zero = manualOn(heard,first);zero.c.enabled=0;zero.c.wireStart=0;check(zero.controller.startStillPlanned("owner-A",first),"reboot zeros are ambiguous: the claim stands");
        var absent = manualOn(heard,first);absent.c.enabled=0;absent.c.wireStart=nil;check(absent.controller.startStillPlanned("owner-A",first),"a zero with no time reading is ambiguous: the claim stands");
        var blank = manualOn(heard,first);blank.c.enabled=nil;check(blank.controller.startStillPlanned("owner-A",first),"no reading of the switch: the claim stands");
        heard.clear();var done = Rig();done.controller.setDoneEnabled(true,done.results.adder,heard.adder);confirmWrites(done);start=heard.get(0);heard.clear();done.c.enabled=0;
        check(!done.controller.startStillPlanned("owner-A",start),"a reliable OFF retires a Charge done by claim too");
        // Charge done by rewrites ON with each edit, so that confirmation is the evidence.
        var edited = Rig();edited.controller.setDoneEnabled(true,edited.results.adder,heard.adder);confirmWrites(edited);heard.clear();edited.c.enabled=nil;edited.controller.setDoneTime(9,0,edited.results.adder,heard.adder);edited.reply(true);edited.c.wireStart=edited.sentTime/1000+edited.sentOffset;edited.reply(true);edited.reply(true);
        check(heard.size() == 1,"a confirmed ON write is its own evidence");heard.clear();
        var contradicted = Rig();contradicted.controller.setDoneEnabled(true,contradicted.results.adder,heard.adder);contradicted.reply(true);contradicted.c.wireStart=contradicted.sentTime/1000+contradicted.sentOffset;contradicted.reply(true);contradicted.c.enabled=0;contradicted.reply(true);
        check(heard.isEmpty() && contradicted.results.get(0) == nil,"a reliable OFF read right after the ON is not reassured over");
    }
    /** Whether a "safe to disconnect" notice still speaks for its plan, over every path that ends or replaces that plan. */
    func reassuranceRetires() {
        var heard: JList<Int64> = JList();
        var off = Rig();off.controller.setDoneEnabled(true,off.results.adder,heard.adder);confirmWrites(off);var start: Int64 = heard.get(0);
        check(off.controller.startStillPlanned("owner-A",start),"the notice holds while its plan stands");
        check(off.controller.startStillPlanned("owner-B",start+1),"another scooter's view cannot retire this notice");
        off.c.ready=false;check(off.controller.startStillPlanned("owner-A",start+1),"unknown while disconnected: the claim stands");off.c.ready=true;
        off.controller.setDoneEnabled(false,off.results.adder);check(off.controller.startStillPlanned("owner-A",start),"OFF not confirmed yet");
        off.c.enabled=0;off.reply(true);check(!off.controller.startStillPlanned("owner-A",start),"a confirmed OFF retires the notice");
        var failedOff = Rig();failedOff.arm();var kept: Int64 = failedOff.sentTime;failedOff.controller.setDoneEnabled(false,failedOff.results.adder);failedOff.reply(false);
        check(failedOff.controller.startStillPlanned("owner-A",kept),"a failed OFF leaves the plan and the notice");
        heard.clear();var edit = Rig();edit.controller.setDoneEnabled(true,edit.results.adder,heard.adder);confirmWrites(edit);start=heard.get(0);
        edit.controller.setDoneTime(9,0,edit.results.adder,heard.adder);
        check(edit.controller.startStillPlanned("owner-A",start),"an edit in flight has changed nothing yet");
        confirmWrites(edit);var moved: Int64 = heard.get(heard.size()-1);
        check(moved != start && !edit.controller.startStillPlanned("owner-A",start) && edit.controller.startStillPlanned("owner-A",moved),"a confirmed edit retires the old start and holds the new one");
        heard.clear();var broken = Rig();broken.controller.setDoneEnabled(true,broken.results.adder,heard.adder);confirmWrites(broken);start=heard.get(0);
        broken.controller.setDoneTime(9,0,broken.results.adder,heard.adder);broken.reply(true);broken.c.wireStart=broken.sentTime/1000+broken.sentOffset;broken.reply(true);broken.reply(false);
        check(!broken.controller.startStillPlanned("owner-A",start),"a time already rewritten retires the old claim even when the switch fails");
        heard.clear();var outside = Rig();outside.controller.setDoneEnabled(true,outside.results.adder,heard.adder);confirmWrites(outside);start=heard.get(0);
        outside.c.wireStart=outside.sentTime/1000+outside.sentOffset+3600;check(!outside.controller.startStillPlanned("owner-A",start),"a time changed on the scooter retires the notice");
        heard.clear();var manual = Rig();var first: Int64 = isoTime("2026-10-20T09:00:00Z");var second: Int64 = isoTime("2026-10-20T10:00:00Z");manual.c.wireStart=first/1000-6*3600;manual.controller.setManualEnabled(true,manual.results.adder,heard.adder);confirmWrites(manual);
        start=heard.get(0);check(manual.controller.startStillPlanned("owner-A",start),"the manual notice holds");
        manual.controller.setManualStart(second,manual.results.adder,heard.adder);manual.reply(true);manual.c.wireStart=second/1000-6*3600;manual.reply(true);
        check(!manual.controller.startStillPlanned("owner-A",start) && manual.controller.startStillPlanned("owner-A",second),"a manual edit retires the old start");
        manual.controller.setManualEnabled(false,manual.results.adder);manual.c.enabled=0;manual.reply(true);check(!manual.controller.startStillPlanned("owner-A",second),"turning manual off retires its notice");
    }
    func planner() {
        var boise = tz("America/Boise");var now: Int64 = isoTime("2026-10-20T05:00:00Z");
        var plan = jplan(now,8*60,90,boise,false);
        check(plan.deadlineWallMs == isoTime("2026-10-20T14:00:00Z"),"11 PM -> next 8 AM");
        check(plan.startWallMs == isoTime("2026-10-20T12:10:00Z"),"90 minutes plus 20 minute buffer starts at 6:10");
        check(!plan.startNow && plan.offsetSeconds == -6*3600,"fixed clock offset");
        var whole = jplan(now,8*60,90,boise,true);
        check(whole.startWallMs == isoTime("2026-10-20T12:00:00Z"),"whole-hour models round earlier");
        check(jplan(isoTime("2026-10-20T13:00:00Z"),8*60,90,boise,false).startNow,"insufficient time charges now");
        check(jplan(now,8*60,90.01,boise,false).startWallMs == isoTime("2026-10-20T12:09:00Z"),"fractional minutes round earlier");
        check(!jplan(isoTime("2026-10-20T12:09:00Z"),8*60,90,boise,false).startNow,"one minute before buffered start remains scheduled");
        check(jplan(isoTime("2026-10-20T12:10:00Z"),8*60,90,boise,false).startNow,"exact buffered start charges now");
        check(jplan(isoTime("2026-10-20T12:15:00Z"),8*60,90,boise,false).startNow,"inside added ten-minute reserve charges now rather than waiting");
        check(jnext(isoTime("2026-10-20T14:00:00Z"),8*60,boise) == isoTime("2026-10-21T14:00:00Z"),"exact same minute chooses tomorrow");
        var spring = jplan(isoTime("2027-03-14T06:00:00Z"),8*60,90,boise,false);
        check(spring.deadlineWallMs == isoTime("2027-03-14T14:00:00Z"),"DST next day uses chosen localdeadline");
        check(spring.startWallMs == isoTime("2027-03-14T12:10:00Z") && spring.offsetSeconds == -7*3600,"DST keeps fixed scooter-clock offset, correct elapsed duration");
        check(jnext(isoTime("2027-03-14T10:00:00Z"),150,boise) == isoTime("2027-03-15T08:30:00Z"),"past spring gap does not shift tomorrow's chosen time");
        check(jnext(isoTime("2027-03-14T08:00:00Z"),150,boise) == isoTime("2027-03-14T09:30:00Z"),"today's nonexistent time advances through the gap");
        check(jnext(isoTime("2026-11-01T07:00:00Z"),90,boise) == isoTime("2026-11-01T07:30:00Z"),"fall overlap selects first future occurrence");
        check(jnext(isoTime("2026-11-01T08:00:00Z"),90,boise) == isoTime("2026-11-01T08:30:00Z"),"fall overlap retains second occurrence after first has passed");
        var fall = jplan(isoTime("2026-11-01T05:00:00Z"),8*60,90,boise,false);
        check(fall.deadlineWallMs == isoTime("2026-11-01T15:00:00Z"),"fall deadline uses next local8AM");
        var halfDst = jplan(isoTime("2026-10-03T12:00:00Z"),8*60,90,tz("Australia/Lord_Howe"),true);
        check((halfDst.startWallMs/1000+Int64(halfDst.offsetSeconds))%3600 == 0,"half-hour DST respects the wire whole-hour domain");
        check(halfDst.deadlineWallMs-halfDst.startWallMs>=110*60_000,"rounding preserves the 90 minute estimate plus 20 minute reserve");
        for bad in [Double.nan,Double.infinity,-1,0,3000] {
            var rejected = false;if (try? ChargeScheduleController.plan(now,480,bad,boise,false)) == nil {rejected=true;};check(rejected,"reject bad duration");
        }
    }
    func transactions() {
        var r = Rig();r.arm();check(r.controller.view().doneByEnabled && !r.controller.view().manualEnabled,"done-by is distinct from manual");
        check(r.controller.view().startWallMs == r.sentTime,"display actual UTC start");check(!r.saved.isEmpty(),"confirmed intent persisted");
        r.controller.setManualEnabled(true,r.results.adder);check(r.results.get(1).contains("Disable Charge done by"),"manual mutually exclusive");
        r.controller.setDoneEnabled(false,r.results.adder);check(r.writes.get(3).equals("off"),"paused state can disable");r.reply(true);check(!r.controller.view().doneByEnabled,"disabled afterconfirmation");
        for failure in 0..<(3) {
            var f = Rig();f.enable();for step in 0..<(failure) {f.reply(true);};f.reply(false);
            check(!f.controller.view().doneByEnabled,"failure doesn't claim doneby");check(!f.controller.busy(),"failure releasestransaction");check(f.writes.size() == failure+1,"failure stops writes");check(f.results.size() == 1 && f.results.get(0) != nil,"failure reportedonce");
        }
        var cross = Rig();cross.enable();cross.c.scope="owner-B";cross.reply(true);check(cross.writes.size() == 1,"profile switch aborts continuation");check(cross.results.get(0).contains("Connection changed"),"profile switch reported");
        var reconnect = Rig();reconnect.enable();reconnect.c.generation += 1;reconnect.reply(true);check(reconnect.writes.size() == 1,"new session aborts continuation");
        var zoneChange = Rig();zoneChange.enable();zoneChange.c.zone=tz("UTC");zoneChange.reply(true);check(zoneChange.writes.size() == 1,"timezonechangeabortspartialprogramming");
        var lostCallback = Rig();lostCallback.enable();lostCallback.c.ready=false;lostCallback.controller.observe();
        check(!lostCallback.controller.busy() && lostCallback.results.size() == 1,"disconnect observation releases even a dropped BLE callback");
        lostCallback.reply(false);check(lostCallback.results.size() == 1,"late failure callback is ignored after connection observation");
        var cancel = Rig();cancel.enable();cancel.controller.cancel();cancel.reply(true);check(cancel.writes.size() == 1 && cancel.results.isEmpty(),"maintenance cancel no late callback/write");
        var now = Rig();now.c.now=isoTime("2026-10-20T13:00:00Z");now.enable();check(now.writes.equals(["off"]),"too late sends only disable");now.reply(true);check(now.results.get(0).startsWith("Charging now"),"charge-now explained");check(!now.controller.view().doneByEnabled,"no tomorrow schedule claimed");
        var elapsed = Rig();elapsed.enable();elapsed.reply(true);elapsed.c.now=elapsed.sentTime+1;elapsed.reply(true);
        check(elapsed.writes.get(2).equals("off"),"start passed during confirmation disables instead of arming expiredtimestamp");
        elapsed.reply(true);check(!elapsed.controller.view().doneByEnabled && elapsed.results.get(0).startsWith("Charging now"),"late transaction reports chargingnow");
        var changedCap = Rig();changedCap.enable();changedCap.reply(true);changedCap.c.target=85;changedCap.reply(true);
        check(changedCap.writes.size() == 2 && !changedCap.controller.view().doneByEnabled && changedCap.results.get(0).startsWith("Charge limit changed"),"ceiling change before enable aborts stale estimate");
        var finalCap = Rig();finalCap.enable();finalCap.reply(true);finalCap.reply(true);finalCap.c.target=85;finalCap.reply(true);
        check(!finalCap.controller.view().doneByEnabled && finalCap.controller.view().manualEnabled,"ceiling change after enable preserves actual schedule without false deadline");
        var cap = Rig();cap.c.target=85;cap.c.estimateMinutes=20;cap.arm();check(cap.sentTime == isoTime("2026-10-20T13:20:00Z"),"uses ETA to actual 85 percent cap plus 20 minute reserve");
        var manual = Rig();manual.controller.setManualStart(isoTime("2026-10-20T12:00:00Z"),manual.results.adder);manual.reply(true);manual.reply(true);
        check(manual.writes.size() == 2 && !manual.controller.view().manualEnabled,"time edit does not enable");
        manual.controller.setManualEnabled(true,manual.results.adder);manual.reply(true);manual.reply(true);manual.reply(true);check(manual.controller.view().manualEnabled,"manual active persisted");
        manual.c.enabled=0;manual.recreate();check(manual.controller.view().manualEnabled,"manual reboot zero doesn't hideownedon");
        manual.controller.setManualEnabled(false,manual.results.adder);check(manual.writes.get(manual.writes.size()-1).equals("off"),"disable sends even when wirealreadyzero");manual.reply(true);check(!manual.controller.view().manualEnabled,"manual disable clearsownedstate");
    }
    func reconciliation() {
        var r = Rig();r.arm();var commands: Int = r.writes.size();r.c.ready=false;r.advance(3600_000);r.controller.observe();check(r.controller.view().doneByEnabled,"disconnectretain");
        r.c.ready=true;r.c.generation += 1;r.c.enabled=0;r.c.wireStart=0;r.recreate();check(r.controller.view().doneByEnabled,"missing time/rebootzero retained");check(r.writes.size() == commands,"reconnectneverrearms");
        r.c.charging=1;r.advance(1);r.controller.observe();check(r.controller.view().doneByEnabled,"one early sample insufficient");r.advance(4000);r.controller.observe();check(r.controller.view().doneByEnabled,"earlycharging mustpersist");r.advance(1000);r.controller.observe();check(!r.controller.view().doneByEnabled,"sustainedearlychargingretires");
        var settle = Rig();settle.arm();settle.c.charging=1;settle.advance(2000);settle.controller.observe();settle.advance(10_000);settle.controller.observe();check(settle.controller.view().doneByEnabled,"commandsettlinggrace");
        var ended = Rig();ended.arm();ended.c.soc=100;ended.controller.observe();check(!ended.controller.view().doneByEnabled && !ended.controller.view().manualEnabled,"completed targetclearsboth despitewire1");
        var capped = Rig();capped.c.target=85;capped.arm();capped.c.soc=85;capped.controller.observe();check(!capped.controller.view().doneByEnabled,"lowercaptargetretires");
        var past = Rig();past.arm();past.c.now=past.sentTime+120_000;past.c.charging=0;past.controller.observe();check(!past.controller.view().doneByEnabled,"nonchargingafterstartretires");
        var started = Rig();started.arm();started.c.now=started.sentTime+120_000;started.c.charging=1;started.controller.observe();check(started.controller.view().doneByEnabled,"chargingatscheduledstartkeepsdeadlineuntilcomplete");
        var external = Rig();external.arm();external.c.wireStart! += 3600;external.controller.observe();check(!external.controller.view().doneByEnabled && external.controller.view().manualEnabled,"positive changedtimefollowsdevice");
        var stale = Rig();stale.arm();stale.c.charging=nil;stale.c.soc=nil;stale.c.ready=false;stale.advance(2*24*3600_000);stale.controller.observe();check(stale.controller.view().doneByEnabled,"old cachedvaluesneverretire");
        var newCap = Rig();newCap.c.target=85;newCap.arm();newCap.c.target=100;newCap.c.soc=85;newCap.controller.observe();check(!newCap.controller.view().doneByEnabled && newCap.controller.view().manualEnabled,"chargeceilingeditpreservesstartbutretiresobsoleteestimate");
        var dst = Rig();dst.c.now=isoTime("2026-11-01T05:00:00Z");dst.arm();var changedStart: Int64 = isoTime("2026-11-01T16:00:00Z");
        dst.c.wireStart=changedStart/1000+dst.sentOffset;dst.controller.observe();check(dst.controller.view().startWallMs == changedStart,"changed wire time keeps original RTC offset across DST");
        var unownedDst = Rig();unownedDst.c.now=isoTime("2026-11-01T05:00:00Z");unownedDst.c.wireStart=changedStart/1000-6*3600;
        check(unownedDst.controller.view().startWallMs == changedStart,"unowned readback uses current RTC offset not pseudo UTC offset");
        var unknown = Rig();unknown.c.enabled=1;unknown.c.wireStart=isoTime("2026-10-20T12:00:00Z")/1000-6*3600;check(unknown.controller.view().manualEnabled,"unownedwireonstilldisplayed");check(unknown.saved.isEmpty(),"readbackaloneisnotownedintent");
    }
    func gating() {
        var r = Rig();r.c.charging=0;r.enable();check(r.results.get(0).equals("Connect a charger first") && r.writes.isEmpty(),"unpluggedtapmessage");
        r.controller.setDoneTime(7,30,r.results.adder);check(r.results.get(1) == nil && r.controller.view().doneByMinuteOfDay == 450 && r.writes.isEmpty(),"unplugged time preference edit allowed without commands");
        r.c.charging=1;r.c.estimateMinutes=nil;r.enable();check(r.results.get(2).equals("Wait for a charging time estimate") && r.writes.isEmpty(),"waitforETA");
        r.c.target=nil;r.c.estimateMinutes=90;r.enable();check(r.writes.isEmpty(),"unknowncapblocksestimate");
        r.c.target=100;r.c.toggleReason="Stop the scooter first";r.enable();check(r.results.get(4).equals("Stop the scooter first"),"mutationgate surfaced");
        var ready = Rig();ready.c.ready=false;ready.enable();check(ready.results.get(0).equals("Connect a charger first"),"disconnectednoenable");
        var editing = Rig();editing.controller.setDoneTime(7,30,editing.results.adder);check(editing.controller.view().doneByMinuteOfDay == 450 && editing.writes.isEmpty(),"preferredtimeeditdoesnotarm");
        editing.enable();editing.controller.setManualStart(editing.c.now+3600_000,editing.results.adder);check(editing.results.get(1).contains("Wait"),"busyblocksconcurrentrequest");
        var noTime = Rig();noTime.c.timeReason="Time setting unavailable";
        check(noTime.controller.view().manualBlockedReason == nil && noTime.controller.view().manualTimeBlockedReason.equals("Time setting unavailable"),"time gate independent from switch gate");
        noTime.controller.setManualStart(noTime.c.now+3600_000,noTime.results.adder);check(noTime.writes.isEmpty() && noTime.results.get(0).equals("Time setting unavailable"),"time refusal before clock write");
        var invalid = Rig();invalid.controller.setDoneTime(30,0,invalid.results.adder);check(invalid.results.get(0).contains("valid"),"invalidpickerrejected");
    }
    func startupEstimateGuard() {
        var reason = "Wait for charger detection or select a charger";
        var pending = Rig();pending.c.estimateUnavailableReason=reason;
        check(reason.equals(pending.controller.view().doneByBlockedReason),"Startup estimate reason is visible despite a usable raw-rate ETA");
        pending.enable();
        check(pending.writes.isEmpty() && pending.results.size() == 1 && reason.equals(pending.results.get(0)),"Unknown automatic family cannot write a done-by schedule");
        pending.controller.setDoneTime(9,15,pending.results.adder);
        check(pending.results.get(1) == nil && pending.controller.view().doneByMinuteOfDay == 555 && pending.writes.isEmpty(),"Startup guard still permits choosing a finish-time preference");
        check(pending.controller.view().manualBlockedReason == nil && pending.controller.view().manualTimeBlockedReason == nil,"Startup guard does not block manual controls");
        pending.c.ready=false;pending.controller.observe();pending.c.ready=true;pending.c.generation += 1;pending.recreate();pending.controller.observe();
        check(pending.writes.isEmpty(),"Blocked startup and reconnect never arm a schedule automatically");
        pending.c.estimateUnavailableReason=nil;pending.controller.observe();
        check(pending.writes.isEmpty(),"Detection becoming ready does not retry a refused schedule");
        pending.results.clear();pending.arm();
        check(pending.controller.view().doneByEnabled,"Explicit activation proceeds once the charger family is available");

        var manual = Rig();manual.c.estimateUnavailableReason=reason;
        manual.controller.setManualStart(manual.c.now+3600_000,manual.results.adder);manual.reply(true);manual.reply(true);
        manual.controller.setManualEnabled(true,manual.results.adder);manual.reply(true);manual.reply(true);manual.reply(true);
        check(manual.controller.view().manualEnabled,"Manual start and enable remain usable during charger identification");
        manual.controller.setManualEnabled(false,manual.results.adder);manual.reply(true);
        check(!manual.controller.view().manualEnabled,"Manual cancellation remains usable during charger identification");

        var active = Rig();active.arm();var deadline: Int64 = active.controller.view().doneByWallMs;
        active.c.charging=1;active.c.estimateUnavailableReason=reason;
        active.controller.setDoneTime(9,0,active.results.adder);
        check(active.writes.size() == 3 && reason.equals(active.results.get(1)) && active.controller.view().doneByWallMs == deadline,
                "Active charging update refuses an unidentified fresh estimate without changing the existing plan");
        active.controller.setDoneEnabled(false,active.results.adder);
        check(active.writes.size() == 4 && active.writes.get(3).equals("off"),"Estimate guard does not prevent done-by cancellation");
        active.reply(true);check(!active.controller.view().doneByEnabled,"Done-by cancellation completes during identification");

        var paused = Rig();paused.arm();paused.c.estimateUnavailableReason=reason;paused.c.estimateMinutes=nil;
        paused.controller.setDoneTime(9,30,paused.results.adder);paused.reply(true);
        check(paused.sentTime == isoTime("2026-10-20T13:40:00Z"),"Paused explicit edit still reuses the verified saved duration");
        paused.c.wireStart=paused.sentTime/1000+paused.sentOffset;paused.reply(true);paused.reply(true);
        check(paused.results.get(1) == nil && paused.controller.view().doneByEnabled,"Paused edit completes without requiring charger identification");
    }
    func persistence() {
        var r = Rig();r.arm();var encoded = r.saved.get("owner-A");var decoded = ChargeScheduleController.decode(encoded);
        check(decoded.mode == 2 && decoded.minute == 480 && decoded.target == 100 && decoded.start == r.sentTime,"persistallownedfields");
        // A schedule saved by the ten-minute-buffer release is already on the scooter.
        // Recreating the controller must preserve that start until an explicit edit.
        decoded.start+=10*60_000;decoded.wire+=600;decoded.calculatedWire+=600;
        r.saved.put("owner-A",ChargeScheduleController.encode(decoded));r.c.wireStart=decoded.wire;
        var writes: Int = r.writes.size();r.recreate();r.controller.observe();
        check(r.controller.view().doneByEnabled && r.controller.view().startWallMs == decoded.start,"existing ten-minute-buffer schedule survives upgrade without moving its start");
        check(r.writes.size() == writes,"upgrade does not reprogram a saved schedule");
        var cautious = Rig();cautious.c.estimateMinutes=130;cautious.arm();
        var oldStart: Int64 = cautious.sentTime;var oldWrites: Int = cautious.writes.size();
        cautious.c.estimateMinutes=90;cautious.recreate();cautious.controller.observe();
        check(cautious.controller.view().startWallMs == oldStart && cautious.writes.size() == oldWrites,
                "A previously programmed cautious plan is not silently rescheduled by an estimator upgrade");
        for bad in ["", "2|2|480|0|0|0|0|100|90|false", "1|2|480|0|0|0|0|100|90|false", "1|2|480|1|2|3|4|NaN|90|false", "1|2|1500|1|2|3|4|100|90|false", "garbage"] {
            check(ChargeScheduleController.decode(bad).mode == 0,"malformedrecordcannotarm");}
        r.c.scope="owner-B";check(!r.controller.view().doneByEnabled,"profilesisolated");r.c.scope="simulation:owner-A";check(!r.controller.view().doneByEnabled,"simulationisolated");
    }
    func preferences() {
        var offline = Rig();offline.c.ready=false;offline.c.charging=nil;offline.c.timeReason="Unsupported model";offline.c.toggleReason="Connect first";
        check(offline.controller.view().timeBlockedReason == nil,"local preference ignores transport/capability mutation gates");
        offline.controller.setDoneTime(9,45,offline.results.adder);offline.recreate();
        check(offline.results.get(0) == nil && offline.controller.view().doneByMinuteOfDay == 585 && offline.writes.isEmpty(),"offline preference survives recreation without BLE");
        offline.c.scope="owner-B";check(offline.controller.view().doneByMinuteOfDay == 480,"offline preference isolated per scooter");
        offline.controller.setDoneTime(10,15,offline.results.adder);offline.c.scope="owner-A";
        check(offline.controller.view().doneByMinuteOfDay == 585,"other scooter preference cannot change original");
        offline.c.scope="";offline.controller.setDoneTime(9,0,offline.results.adder);
        check(offline.results.get(2).equals("Choose a scooter first") && !offline.saved.containsKey(""),"missing profile cannot store global preference");
        var active = Rig();active.arm();var start: Int64 = active.controller.view().startWallMs,deadline=active.controller.view().doneByWallMs;var commands: Int = active.writes.size();
        active.c.ready=false;
        active.controller.setDoneTime(9,30,active.results.adder);
        check(active.results.get(1) == nil && active.controller.view().doneByMinuteOfDay == 570,"disconnected active plan allows preferred deadline edit");
        check(active.writes.size() == commands && active.controller.view().startWallMs == start && active.controller.view().doneByWallMs == deadline,"offline active preference edit does not reprogram or mislabel existing plan");
        active.c.ready=false;active.controller.setDoneTime(10,30,active.results.adder);active.recreate();
        check(active.controller.view().doneByEnabled && active.controller.view().doneByWallMs == deadline && active.controller.view().doneByMinuteOfDay == 630,"active disconnected preference preserves plan through restart");
        active.c.ready=true;active.controller.setDoneEnabled(false,active.results.adder);active.c.enabled=0;active.reply(true);
        active.c.charging=1;active.enable();active.reply(true);active.c.wireStart=active.sentTime/1000+active.sentOffset;active.reply(true);active.c.enabled=1;active.c.charging=0;active.reply(true);
        check(active.controller.view().doneByWallMs == isoTime("2026-10-20T16:30:00Z"),"next enable uses edited preference");
        var captured = Rig();var manual: Int64 = isoTime("2026-10-20T11:00:00Z");captured.c.wireStart=manual/1000-6*3600;
        check(captured.controller.view().manualStartWallMs == manual,"unowned native start is available as a manual preference");
        captured.arm();check(captured.controller.view().manualStartWallMs == manual && captured.controller.view().startWallMs != manual,"first done-by overwrite captures preexisting native time");
        check(captured.controller.view().manualTimeBlockedReason.equals("Disable Charge done by first"),"manual time stays blocked while done-by active");
        var retryManual = Rig();retryManual.c.wireStart=manual/1000-6*3600;retryManual.controller.setManualEnabled(true,retryManual.results.adder);
        retryManual.reply(true);retryManual.reply(true);retryManual.reply(false);
        check(retryManual.controller.view().manualStartWallMs == manual && !retryManual.controller.view().manualEnabled,"failed manual enable preserves chosen native preference for retry");
        retryManual.controller.setManualEnabled(true,retryManual.results.adder);check(retryManual.writes.get(3).equals("clock"),"manual enable retry doesn't require choosing the same time again");
        var busy = Rig();busy.enable();busy.controller.setDoneTime(9,0,busy.results.adder);
        check(busy.results.get(0).contains("Wait") && busy.controller.view().doneByMinuteOfDay == 480,"in-flight activation cannot race local preference save");
        let v1Wire: Int64 = start/1000-6*3600; let v1Armed: Int64 = isoTime("2026-10-20T05:00:00Z"); var v1 = "1|2|480|\(start)|\(v1Wire)|\(deadline)|\(v1Armed)|100.0|90.0|false";
        var legacy = Rig();legacy.saved.put("owner-A",v1);legacy.recreate();legacy.c.charging=0;
        check(legacy.controller.view().doneByEnabled && legacy.controller.view().manualStartWallMs == 0,"v1 active done-by cannot fabricate lost manual preference");
        legacy.controller.setDoneEnabled(false,legacy.results.adder);legacy.reply(true);
        check(legacy.writes.equals(["off"]) && legacy.controller.view().manualStartWallMs == 0,"v1 cancellation without manual preference only disables");
        let manualWire: Int64 = manual/1000-6*3600; let manualDeadline: Int64 = manual+86400000; let manualArmed: Int64 = isoTime("2026-10-20T05:00:00Z"); var manualV1 = "1|1|480|\(manual)|\(manualWire)|\(manualDeadline)|\(manualArmed)|100.0|0.0|false";
        check(ChargeScheduleController.decode(manualV1).manualStart == manual,"v1 genuine manual start migrates");
        check(ChargeScheduleController.decode(manualV1.replace("|0.0|false","|90.0|false")).manualStart == 0,"v1 downgraded calculated schedule not mistaken for prior manual preference");
        var migrated = ChargeScheduleController.decode(manualV1);
        check(ChargeScheduleController.encode(migrated).startsWith("5|") && ChargeScheduleController.decode(ChargeScheduleController.encode(migrated)).manualStart == manual,"new schema roundtrips migrated preference");
        check(ChargeScheduleController.decode(ChargeScheduleController.encode(migrated).replace("|\(manual)","|-1")).mode == 0,"invalid v3 timestamp rejected");
        var v2 = legacyRecord(ChargeScheduleController.encode(migrated),11,"2");
        check(ChargeScheduleController.decode(v2).manualStart == manual && ChargeScheduleController.decode(v2).calculatedWire == 0,"v2 manual preference remains readable");
    }
    @discardableResult func armedWithManual() -> RigImpl {
        var r = Rig();var manual: Int64 = isoTime("2026-10-20T11:00:00Z");
        r.controller.setManualStart(manual,r.results.adder);r.reply(true);r.c.wireStart=r.sentTime/1000+r.sentOffset;r.reply(true);
        check(r.controller.view().manualStartWallMs == manual,"confirmed manual edit saves separate preference");r.writes.clear();r.results.clear();r.arm();return r;
    }
    func restoration() {
        var success = armedWithManual();var preferred: Int64 = success.controller.view().manualStartWallMs;var before: Int = success.writes.size();
        success.controller.setDoneEnabled(false,success.results.adder);check(success.writes.get(before).equals("off"),"restore starts with OFF");
        success.c.enabled=0;success.reply(true);
        check(!success.controller.view().doneByEnabled && !success.controller.view().manualEnabled && success.controller.busy(),"confirmed OFF reflected before restoration completes");
        check(success.writes.get(before+1).equals("clock"),"clock restored only after OFF acknowledgement");success.reply(true);
        check(success.writes.get(before+2).equals("time") && success.sentTime == preferred,"restores user's manual time instead of calculated start");
        success.c.wireStart=success.sentTime/1000+success.sentOffset;success.reply(true);
        check(success.results.get(1) == nil && !success.controller.busy() && !success.controller.view().manualEnabled,"restoration succeeds without enabling manual schedule");
        check(success.controller.view().startWallMs == preferred && success.controller.view().manualStartWallMs == preferred,"both actual and preferred time match after restore");
        check(success.writes.subList(before,success.writes.size()).equals(["off","clock","time"]),"restoration never emits ON");
        success.recreate();check(success.controller.view().manualStartWallMs == preferred && !success.controller.view().manualEnabled,"restored preference/off survive recreation");
        var stale = armedWithManual();stale.c.now=isoTime("2026-10-20T11:30:00Z");stale.controller.setDoneEnabled(false,stale.results.adder);stale.c.enabled=0;stale.reply(true);stale.reply(true);
        check(stale.sentTime == isoTime("2026-10-21T11:00:00Z"),"stale manual time advances to next chosen local occurrence");stale.c.wireStart=stale.sentTime/1000+stale.sentOffset;stale.reply(true);
        check(stale.controller.view().manualStartWallMs == stale.sentTime,"rolled manual time persisted");
        for failure in 0..<(3) {
            var failed = armedWithManual();failed.controller.setDoneEnabled(false,failed.results.adder);
            for step in 0..<(failure) {if step == 0 {failed.c.enabled=0;};failed.reply(true);};failed.reply(false);
            check(failed.writes.size() == 4+failure && !failed.controller.busy(),"restoration failure halts subsequent commands");
            check(failed.results.size() == 2 && failed.results.get(1) != nil,"restoration failure reported exactly once");
            check(failure == 0 ? failed.controller.view().doneByEnabled : !failed.controller.view().doneByEnabled && !failed.controller.view().manualEnabled,"confirmed OFF survives partial restoration failure");
            if failure>0 {check(failed.results.get(1).startsWith("Charge done by is off;"),"partial failure explicitly distinguishes cancellation from restoration");}
            var writes: Int = failed.writes.size();failed.recreate();failed.controller.observe();check(failed.writes.size() == writes,"failed restore never retries automatically");
            check(failed.controller.view().manualStartWallMs == isoTime("2026-10-20T11:00:00Z"),"failure cannot destroy prior manual preference");
        }
        var switched = armedWithManual();switched.controller.setDoneEnabled(false,switched.results.adder);switched.c.enabled=0;switched.reply(true);switched.c.scope="owner-B";switched.reply(true);
        check(switched.writes.size() == 5 && switched.results.get(1).contains("Connection changed"),"profile switch after OFF prevents time restore on other scooter");
        switched.c.wireStart=nil;check(switched.controller.view().manualStartWallMs == 0,"other profile receives no manual preference");switched.c.scope="owner-A";switched.recreate();
        check(!switched.controller.view().doneByEnabled && !switched.controller.view().manualEnabled,"original profile retains acknowledged OFF after switched context");
        var reconnect = armedWithManual();reconnect.controller.setDoneEnabled(false,reconnect.results.adder);reconnect.c.enabled=0;reconnect.reply(true);reconnect.c.generation += 1;reconnect.reply(true);
        check(reconnect.writes.size() == 5 && reconnect.results.get(1).contains("Connection changed"),"new session prevents pending time restoration");
        var dropped = armedWithManual();dropped.controller.setDoneEnabled(false,dropped.results.adder);dropped.c.enabled=0;dropped.reply(true);dropped.c.ready=false;dropped.controller.observe();dropped.reply(false);
        check(dropped.results.size() == 2 && !dropped.controller.busy() && !dropped.controller.view().doneByEnabled,"lost restoration callback/disconnect completes only once and preserves OFF");
        var cancel = armedWithManual();cancel.controller.setDoneEnabled(false,cancel.results.adder);cancel.c.enabled=0;cancel.reply(true);cancel.controller.cancel();cancel.reply(true);
        check(cancel.writes.size() == 5 && cancel.results.size() == 1 && !cancel.controller.busy() && !cancel.controller.view().doneByEnabled,"maintenance cancellation cannot restore or rearm later");
        var unsupported = armedWithManual();unsupported.c.timeReason="Time setting unavailable";unsupported.controller.setDoneEnabled(false,unsupported.results.adder);unsupported.c.enabled=0;unsupported.reply(true);
        check(unsupported.writes.size() == 4 && !unsupported.controller.view().doneByEnabled && unsupported.results.get(1).startsWith("Charge done by is off;"),"time gate still permits cancellation and honestly reports missing restore");
        var priorOn = armedWithManual();priorOn.controller.setDoneEnabled(false,priorOn.results.adder);priorOn.c.enabled=0;priorOn.reply(true);priorOn.reply(true);priorOn.c.wireStart=priorOn.sentTime/1000+priorOn.sentOffset;priorOn.reply(true);
        priorOn.controller.setManualEnabled(true,priorOn.results.adder);priorOn.reply(true);priorOn.reply(true);priorOn.c.enabled=1;priorOn.reply(true);
        check(priorOn.controller.view().manualEnabled,"manual schedule initially active");priorOn.writes.clear();priorOn.results.clear();priorOn.c.charging=1;priorOn.arm();
        priorOn.controller.setDoneEnabled(false,priorOn.results.adder);priorOn.c.enabled=0;priorOn.reply(true);priorOn.reply(true);priorOn.c.wireStart=priorOn.sentTime/1000+priorOn.sentOffset;priorOn.reply(true);
        check(!priorOn.controller.view().manualEnabled && priorOn.writes.equals(["clock","time","on","off","clock","time"]),"restoring previously active manual time still never re-enables schedule");
    }
    @discardableResult func withManualOnly() -> RigImpl {
        var r = Rig();var manual: Int64 = isoTime("2026-10-20T11:00:00Z");r.controller.setManualStart(manual,r.results.adder);r.reply(true);
        r.c.wireStart=r.sentTime/1000+r.sentOffset;r.reply(true);r.writes.clear();r.results.clear();return r;
    }
    func externalManualEdits() {
        var external = withManualOnly();var edited: Int64 = isoTime("2026-10-20T12:00:00Z");external.c.wireStart=edited/1000+external.sentOffset;external.controller.observe();
        check(external.controller.view().startWallMs == edited && external.controller.view().manualStartWallMs == edited,"positive native edit updates genuine manual preference");
        external.recreate();check(external.controller.view().manualStartWallMs == edited,"external manual edit persists");
        external.controller.setManualEnabled(true,external.results.adder);external.reply(true);
        check(external.sentTime == edited,"manual enable preserves external choice rather than overwriting with old time");external.reply(true);external.reply(true);
        var externalDone = withManualOnly();externalDone.c.wireStart=edited/1000+externalDone.sentOffset;externalDone.controller.observe();externalDone.arm();
        check(externalDone.controller.view().manualStartWallMs == edited,"done-by retains most recent external manual choice");
        externalDone.controller.setDoneEnabled(false,externalDone.results.adder);externalDone.c.enabled=0;externalDone.reply(true);externalDone.reply(true);
        check(externalDone.sentTime == edited,"done-by cancellation restores external manual choice");externalDone.c.wireStart=externalDone.sentTime/1000+externalDone.sentOffset;externalDone.reply(true);
        var later: Int64 = edited+3600_000;externalDone.c.wireStart=later/1000+externalDone.sentOffset;externalDone.controller.observe();
        check(externalDone.controller.view().manualStartWallMs == later,"successful restoration returns to ordinary external manual reconciliation");
        var late = withManualOnly();var preferred: Int64 = late.controller.view().manualStartWallMs;late.enable();late.reply(true);var calculated: Int64 = late.sentTime,wire=late.sentTime/1000+late.sentOffset;
        check(ChargeScheduleController.decode(late.saved.get("owner-A")).calculatedWire == wire,"attempted calculated write is journaled before its confirmation");late.reply(false);late.recreate();late.c.wireStart=wire;late.controller.observe();
        check(late.controller.view().startWallMs == calculated && late.controller.view().manualStartWallMs == preferred,"late readback after failed calculated ACK and restart does not become manual preference");
        var dropped = withManualOnly();preferred=dropped.controller.view().manualStartWallMs;dropped.enable();dropped.reply(true);wire=dropped.sentTime/1000+dropped.sentOffset;
        dropped.c.ready=false;dropped.controller.observe();dropped.recreate();dropped.c.ready=true;dropped.c.generation += 1;dropped.c.wireStart=wire;dropped.controller.observe();dropped.reply(true);
        check(dropped.controller.view().manualStartWallMs == preferred,"disconnect/restart during calculated write cannot corrupt manual preference from delayed readback");
        var active = armedWithManual();preferred=active.controller.view().manualStartWallMs;active.c.wireStart! += 1800;active.controller.observe();
        check(active.controller.view().manualStartWallMs == preferred,"changed native time during owned done-by never replaces separate manual preference");
        var collision = Rig();var sameCalculated: Int64 = isoTime("2026-10-20T12:10:00Z");collision.controller.setManualStart(sameCalculated,collision.results.adder);collision.reply(true);collision.c.wireStart=collision.sentTime/1000+collision.sentOffset;collision.reply(true);
        collision.writes.clear();collision.results.clear();collision.arm();collision.c.soc=100;collision.controller.observe();collision.c.wireStart! += 1800;collision.controller.observe();
        check(collision.controller.view().manualStartWallMs == sameCalculated,"retired calculated start matching manual by coincidence does not establish manual context");
        var clockFailure = withManualOnly();clockFailure.enable();clockFailure.reply(false);clockFailure.c.wireStart=edited/1000+clockFailure.sentOffset;clockFailure.controller.observe();
        check(clockFailure.controller.view().manualStartWallMs == edited,"clock failure before calculated write does not suppress genuine external manual edits");
        var empty = Rig();empty.enable();empty.reply(true);var firstCalculated: Int64 = empty.sentTime,firstWire=empty.sentTime/1000+empty.sentOffset;empty.reply(false);
        empty.c.wireStart=firstWire;empty.recreate();
        for observation in 0..<(3) {empty.controller.observe();check(empty.controller.view().startWallMs == firstCalculated && empty.controller.view().manualStartWallMs == 0,"empty preference never infers failed calculated readback as manual time");}
        empty.controller.setManualEnabled(true,empty.results.adder);
        check(empty.writes.size() == 2 && empty.results.get(1).equals("Choose Charge start first"),"unknown manual time remains unset after failed calculated write");
        empty.controller.setDoneTime(9,0,empty.results.adder);empty.enable();empty.reply(true);var secondWire: Int64 = empty.sentTime/1000+empty.sentOffset;empty.reply(false);
        check(secondWire != firstWire && empty.controller.view().manualStartWallMs == 0,"earlier calculated readback is not inferred after another failed attempt replaces the marker");
        empty.recreate();empty.c.wireStart=secondWire;
        check(empty.controller.view().manualStartWallMs == 0,"latest calculated readback also remains unknown after repeated attempts and restart");
        empty.enable();empty.reply(true);empty.c.wireStart=empty.sentTime/1000+empty.sentOffset;empty.reply(true);empty.c.enabled=1;empty.c.charging=0;empty.reply(true);
        check(empty.controller.view().doneByEnabled && empty.controller.view().manualStartWallMs == 0,"later successful done-by activation cannot persist a synthetic manual preference");
        var beforeOff: Int = empty.writes.size();empty.controller.setDoneEnabled(false,empty.results.adder);empty.c.enabled=0;empty.reply(true);
        check(empty.writes.size() == beforeOff+1 && empty.writes.get(beforeOff).equals("off"),"cancelling after unknown manual history sends OFF without restoring a calculated time");
        var emptyDropped = Rig();emptyDropped.enable();emptyDropped.reply(true);var droppedWire: Int64 = emptyDropped.sentTime/1000+emptyDropped.sentOffset;emptyDropped.c.ready=false;emptyDropped.controller.observe();emptyDropped.recreate();
        emptyDropped.c.ready=true;emptyDropped.c.generation += 1;emptyDropped.c.wireStart=droppedWire;emptyDropped.controller.observe();emptyDropped.reply(true);
        check(emptyDropped.controller.view().manualStartWallMs == 0,"disconnect and lost callback with no prior manual preference cannot seed it from a calculated readback");
        var invalid = late.saved.get("owner-A").components(separatedBy: "|");invalid[11]="-1";
        check(ChargeScheduleController.decode((invalid).joined(separator: "|")).mode == 0,"invalid calculated wire marker rejected");
    }
    func connectedPlanEdits() {
        var paused = armedWithManual();var manual: Int64 = paused.controller.view().manualStartWallMs;var oldDeadline: Int64 = paused.controller.view().doneByWallMs;
        paused.controller.setDoneTime(9,30,paused.results.adder);
        check(paused.writes.get(3).equals("clock") && paused.controller.view().doneByMinuteOfDay == 480,"active connected edit starts confirmation without prematurely saving new deadline");
        paused.reply(true);check(paused.sentTime == isoTime("2026-10-20T13:40:00Z"),"paused plan reuses verified 90 minute estimate plus buffer");
        paused.c.wireStart=paused.sentTime/1000+paused.sentOffset;paused.reply(true);paused.reply(true);
        check(paused.results.get(1) == nil && paused.controller.view().doneByMinuteOfDay == 570 && paused.controller.view().doneByWallMs == isoTime("2026-10-20T15:30:00Z"),"connected active edit applies and displays confirmed new deadline");
        check(paused.controller.view().manualStartWallMs == manual,"active update preserves separate manual preference");
        paused.recreate();paused.controller.setDoneTime(10,0,paused.results.adder);paused.reply(true);
        check(paused.sentTime == isoTime("2026-10-20T14:10:00Z"),"captured ETA and SOC survive restart for explicit paused edit");paused.c.wireStart=paused.sentTime/1000+paused.sentOffset;paused.reply(true);paused.reply(true);
        var live = armedWithManual();live.c.charging=1;live.c.soc=80;live.c.estimateMinutes=60;live.controller.setDoneTime(10,0,live.results.adder);live.reply(true);
        check(live.sentTime == isoTime("2026-10-20T14:40:00Z"),"active charging uses fresh live estimate rather than older capture");live.c.wireStart=live.sentTime/1000+live.sentOffset;live.reply(true);live.reply(true);
        check(ChargeScheduleController.decode(live.saved.get("owner-A")).capturedSoc == 80,"fresh update captures current SOC for next paused edit");
        var offline = armedWithManual();offline.c.ready=false;offline.controller.setDoneTime(11,0,offline.results.adder);var commands: Int = offline.writes.size();offline.c.ready=true;offline.c.generation += 1;offline.controller.observe();
        check(offline.writes.size() == commands && offline.controller.view().doneByWallMs == oldDeadline && offline.controller.view().doneByMinuteOfDay == 660,"reconnect does not auto-apply offline preference to active plan");
        for unavailable in 0..<(4) {
            var missing = armedWithManual();if unavailable == 0 {missing.c.soc=nil;};if unavailable == 1 {missing.c.soc=78;};if unavailable == 2 {missing.c.charging=nil;};if unavailable == 3 {missing.c.now=missing.sentTime+1000;}
            missing.controller.setDoneTime(9,0,missing.results.adder);
            check(missing.writes.size() == 3 && missing.results.get(1).contains("fresh charging estimate"),"unverified paused state refuses captured ETA reuse");
            check(missing.controller.view().doneByMinuteOfDay == 480 && missing.controller.view().doneByWallMs == oldDeadline,"refused update preserves original deadline and preference");
        }
        var legacy = armedWithManual();var old = legacyRecord(legacy.saved.get("owner-A"),11,"2");
        legacy.saved.put("owner-A",old);legacy.recreate();legacy.controller.setDoneTime(9,0,legacy.results.adder);
        check(legacy.writes.size() == 3 && legacy.results.get(1).contains("fresh charging estimate"),"legacy active plan cannot invent missing captured SOC");
        for failure in 0..<(3) {
            var failed = armedWithManual();failed.controller.setDoneTime(9,0,failed.results.adder);for step in 0..<(failure) {if step == 1 {failed.c.wireStart=failed.sentTime/1000+failed.sentOffset;};failed.reply(true);};failed.reply(false);
            check(failed.results.size() == 2 && failed.results.get(1) != nil && !failed.controller.busy(),"active update failure completes once");
            check(failed.controller.view().doneByMinuteOfDay == 480 && failed.controller.view().manualStartWallMs == manual,"failed active update never saves unconfirmed new preference or overwrites manual preference");
            if failure<2 {check(failed.controller.view().doneByEnabled && failed.controller.view().doneByWallMs == oldDeadline,"pre-time-confirmation failure retains old plan");}
             else { check(!failed.controller.view().doneByEnabled && failed.results.get(1).contains("not confirmed"),"partial native time change is not falsely called an armed finish deadline");}
        }
        for changed in 0..<(3) {
            var race = armedWithManual();race.controller.setDoneTime(9,0,race.results.adder);
            for step in 0..<(changed) {if step == 1 {race.c.wireStart=race.sentTime/1000+race.sentOffset;};race.reply(true);};race.c.soc=80;
            if changed == 1 {race.c.wireStart=race.sentTime/1000+race.sentOffset;};race.reply(true);
            check(race.results.size() == 2 && race.results.get(1) != nil && !race.controller.busy(),"SOC change during paused transaction prevents stale finish claim");
            check(race.controller.view().doneByMinuteOfDay == 480 && race.controller.view().manualStartWallMs == manual,"SOC race preserves user preferences");
        }
        var late = armedWithManual();late.c.now=isoTime("2026-10-20T11:00:00Z");late.controller.setDoneTime(6,0,late.results.adder);
        check(late.writes.get(3).equals("off"),"updated deadline with insufficient time starts charging now");late.c.enabled=0;late.reply(true);
        check(!late.controller.view().doneByEnabled && late.controller.view().doneByMinuteOfDay == 360 && late.results.get(1).startsWith("Charging now"),"charge-now update saves new preference only after OFF confirmed");
        var bad = paused.saved.get("owner-A").components(separatedBy: "|");bad[12]="NaN";
        check(ChargeScheduleController.decode((bad).joined(separator: "|")).mode == 0,"invalid captured SOC rejected");
    }
    /** Scheduled charging armed by Volt for 11 : 00Z (5 AM Boise) at 41%, the scooter reporting it on and paused. */
    @discardableResult func manualAt41() -> RigImpl {
        var r = withManualOnly();r.c.soc=41;r.c.charging=0;r.controller.setManualEnabled(true,r.results.adder);r.reply(true);r.reply(true);r.c.enabled=1;r.reply(true);
        check(r.results.get(0) == nil && r.controller.view().manualEnabled && r.controller.view().missed == nil,"manual schedule armed without an alert");return r;
    }
    func pastStart(_ r: RigImpl, _ soc: Double?) {r.c.now=isoTime("2026-10-20T11:02:00Z");r.c.sampleMs+=6*3600_000;r.c.charging=0;r.c.soc=soc;r.controller.observe();}
    func missedStarts() {
        var missed = manualAt41();var commands: Int = missed.writes.size();pastStart(missed,41);
        var view = missed.controller.view();
        check(view.missed != nil && !view.missed!.doneBy && !view.missed!.shown && view.missed!.startWallMs == isoTime("2026-10-20T11:00:00Z") && view.missed!.soc == 41 && view.missed!.armedSoc == 41,
                "unchanged battery after the start is a missed start with its time and both levels");
        check(!view.manualEnabled && missed.c.enabled == 1,"a missed start clears the switch despite the scooter's own readback still saying on");
        check(missed.writes.size() == commands,"detecting a missed start never sends a command");
        missed.recreate();check(missed.controller.view().missed != nil,"the alert survives a restart before anyone saw it");
        var taken = missed.controller.takeUnshownMissed();
        check(taken != nil && taken!.startWallMs == isoTime("2026-10-20T11:00:00Z") && missed.controller.takeUnshownMissed() == nil,"the background notice is taken once");
        missed.recreate();missed.controller.observe();check(missed.controller.takeUnshownMissed() == nil && missed.controller.view().missed!.shown,"a restart neither repeats the notice nor loses the unanswered alert");
        missed.controller.acknowledgeMissed();missed.recreate();check(missed.controller.view().missed == nil,"acknowledging clears the alert for good");
        var d = missed.controller.diagnostics()!;
        check(d.mode == 0 && d.outcome == ChargeScheduleController.Outcome.missed && d.outcomeMode == 1 && d.outcomeSoc == 41 && d.armedSoc == 41 && d.outcomeEnabled == 1
                 && missed.c.wireStart == d.outcomeWireStart && d.clockOffsetSeconds == -6*3600 && d.target == 100 && d.readEnabled == 1 && d.alert == 0,"diagnostics keep the missed intention's numbers");

        // Council review of 4e7c8802 (finding 1, neighbouring fields) :  a schedule switch from a status frame older than the
        // readings' freshness rule is unknown in the diagnostics, at the outcome and in the readback; behaviour is unchanged.
        var stale = manualAt41();stale.c.statusStale=true;var staleCommands: Int = stale.writes.size();pastStart(stale,41);
        var sd = stale.controller.diagnostics()!;
        check(stale.controller.view().missed != nil && stale.writes.size() == staleCommands && sd.outcome == ChargeScheduleController.Outcome.missed,"a stale status frame finds the same miss, sending nothing");
        check(sd.outcomeEnabled == nil && sd.readEnabled == nil,"a stale status frame leaves the switch unknown at the outcome and in the readback: \(String(describing: sd.outcomeEnabled)) \(String(describing: sd.readEnabled))");
        check(sd.outcomeSoc == 41 && sd.generation == 1,"the rest of the outcome is kept, on generation 1: \(String(describing: sd.outcomeSoc)) \(sd.generation)");
        check(ChargeScheduleController.diagnostics(stale.saved.get("owner-A")).generation == -1,"a decoded record was taken on no connection");

        var drift = manualAt41();pastStart(drift,42);check(drift.controller.view().missed != nil,"one point of reading noise is still a missed start");
        var drained = manualAt41();pastStart(drained,40);check(drained.controller.view().missed != nil && drained.controller.view().missed!.soc == 40,"standby drain is still a missed start");
        var charged = manualAt41();pastStart(charged,60);
        check(charged.controller.view().missed == nil && !charged.controller.view().manualEnabled && charged.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.startPassed,
                "a battery that rose charged, then stopped (unplugged or done): retired quietly");
        var twoPoints = manualAt41();pastStart(twoPoints,43);check(twoPoints.controller.view().missed == nil,"two points is a charge, not reading noise");
        var unknown = manualAt41();pastStart(unknown,nil);
        check(unknown.controller.view().missed == nil && !unknown.controller.view().manualEnabled,"unknown battery retires quietly rather than guessing");
        var unarmed = withManualOnly();unarmed.c.soc=nil;unarmed.c.charging=0;unarmed.controller.setManualEnabled(true,unarmed.results.adder);unarmed.reply(true);unarmed.reply(true);unarmed.c.enabled=1;unarmed.reply(true);
        pastStart(unarmed,41);check(unarmed.controller.view().missed == nil,"no battery level at arming gives no baseline: quiet");
        var waiting = manualAt41();waiting.c.now=isoTime("2026-10-20T11:01:00Z");waiting.c.soc=41;waiting.controller.observe();
        check(waiting.controller.view().missed == nil && waiting.controller.view().manualEnabled,"inside the start grace nothing is decided");
        var charging = manualAt41();charging.c.now=isoTime("2026-10-20T11:02:00Z");charging.c.charging=1;charging.controller.observe();
        check(charging.controller.view().missed == nil && charging.controller.view().manualEnabled,"charging at the start is the schedule working");

        var rearm = manualAt41();pastStart(rearm,41);rearm.c.charging=1;rearm.controller.setManualEnabled(true,rearm.results.adder);rearm.reply(true);
        check(rearm.sentTime == isoTime("2026-10-21T11:00:00Z"),"re-arming uses the next occurrence");rearm.c.wireStart=rearm.sentTime/1000+rearm.sentOffset;rearm.reply(true);rearm.reply(true);
        check(rearm.controller.view().missed == nil && rearm.controller.view().manualEnabled && rearm.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.none,"re-arming clears the alert");
        check(ChargeScheduleController.decode(rearm.saved.get("owner-A")).alert == 0,"re-armed record carries no alert");

        var off = manualAt41();pastStart(off,41);commands=off.writes.size();off.controller.turnOffMissed(off.results.adder);
        check(off.writes.size() == commands+1 && off.writes.get(commands).equals("off"),"Turn off schedule sends only OFF");
        off.reply(false);check(off.controller.view().missed != nil && off.results.get(1) != nil,"an unconfirmed OFF keeps the alert");
        off.controller.turnOffMissed(off.results.adder);off.c.enabled=0;off.reply(true);
        check(off.results.get(2) == nil && off.controller.view().missed == nil && off.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.missed,"a confirmed OFF clears the alert and keeps the outcome");
        var offline = manualAt41();pastStart(offline,41);offline.c.ready=false;commands=offline.writes.size();offline.controller.turnOffMissed(offline.results.adder);
        check(offline.writes.size() == commands && offline.results.get(1).equals("Connect the scooter first") && offline.controller.view().missed != nil,"offline turn-off sends nothing and keeps the alert");

        var doneBy = Rig();doneBy.arm();var start: Int64 = doneBy.controller.view().startWallMs;doneBy.c.now=doneBy.controller.view().doneByWallMs+180_000;doneBy.c.charging=0;doneBy.controller.observe();
        check(doneBy.controller.view().missed != nil && doneBy.controller.view().missed!.doneBy && doneBy.controller.view().missed!.startWallMs == start && doneBy.controller.view().missed!.armedSoc == 79,
                "Charge done by found after its deadline is still a missed start, not just an ended plan");
        check(doneBy.controller.diagnostics()!.outcomeMode == 2 && doneBy.controller.diagnostics()!.armedSoc == 79,"done-by arming records the battery separately");
        var doneByCharged = Rig();doneByCharged.arm();doneByCharged.c.now=doneByCharged.controller.view().doneByWallMs+180_000;doneByCharged.c.charging=0;doneByCharged.c.soc=97;doneByCharged.controller.observe();
        check(doneByCharged.controller.view().missed == nil && doneByCharged.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.ended,"done-by that charged and stopped below the limit ends quietly");
        var doneByOff = Rig();doneByOff.arm();doneByOff.c.now=start+180_000;doneByOff.c.charging=0;doneByOff.controller.observe();
        doneByOff.controller.turnOffMissed(doneByOff.results.adder);check(doneByOff.writes.get(doneByOff.writes.size()-1).equals("off"),"done-by turn-off starts with OFF");

        var changed = manualAt41();var moved: Int64 = isoTime("2026-10-21T11:00:00Z");changed.c.wireStart=moved/1000-6*3600;pastStart(changed,41);
        check(changed.controller.view().missed != nil && changed.controller.view().missed!.startWallMs == isoTime("2026-10-20T11:00:00Z"),"a start the scooter moved after missing it is still reported with its original time");
        check(changed.controller.view().manualEnabled && changed.controller.view().startWallMs == moved,"the moved native schedule is shown as the scooter reports it");
        check(changed.controller.view().missed!.armedSoc == 41 && changed.controller.view().missed!.soc == 41 && changed.controller.diagnostics()!.outcomeArmedSoc == 41,
                "the moved start keeps the missed intention's own arming battery");
        changed.recreate();check(changed.controller.view().missed!.armedSoc == 41,"the missed intention's arming battery survives a restart");
        var editedAfter = manualAt41();pastStart(editedAfter,41);editedAfter.c.soc=60;editedAfter.c.charging=1;
        editedAfter.controller.setManualStart(isoTime("2026-10-21T11:00:00Z"),editedAfter.results.adder);editedAfter.reply(true);
        editedAfter.c.wireStart=editedAfter.sentTime/1000+editedAfter.sentOffset;editedAfter.reply(true);
        check(editedAfter.controller.view().missed != nil && editedAfter.controller.view().missed!.armedSoc == 41 && editedAfter.controller.view().missed!.soc == 41,
                "editing Charge start after an unanswered miss does not rewrite that miss's battery levels");
        var started = manualAt41();started.c.now=isoTime("2026-10-20T11:02:00Z");started.c.sampleMs+=6*3600_000;started.c.charging=1;started.controller.observe();
        started.recreate();started.c.now+=30_000;started.c.sampleMs+=30_000;started.c.charging=0;started.c.soc=41;started.controller.observe();
        check(started.controller.view().missed == nil && !started.controller.view().manualEnabled && started.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.startPassed,
                "a start Volt saw charging, then stopping within the noise tolerance, is not a missed start, even across a restart");
        var early = manualAt41();early.c.now=isoTime("2026-10-20T10:59:00Z");early.c.charging=1;early.controller.observe();
        early.c.now=isoTime("2026-10-20T11:02:00Z");early.c.charging=0;early.controller.observe();
        check(early.controller.view().missed != nil,"charging seen only before the start is not evidence that the start fired");
        var edited = manualAt41();edited.c.wireStart=moved/1000-6*3600;edited.c.now=isoTime("2026-10-20T08:00:00Z");edited.controller.observe();
        check(edited.controller.view().missed == nil && edited.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.changedOnScooter,"an edit before the start is a change, not a miss");

        var native0 = Rig();native0.c.enabled=1;native0.c.charging=0;native0.c.soc=41;native0.c.wireStart=isoTime("2026-10-20T11:00:00Z")/1000-6*3600;native0.c.now=isoTime("2026-10-20T12:00:00Z");
        native0.controller.observe();check(native0.controller.view().missed == nil && native0.controller.view().manualEnabled,"a native schedule Volt never armed is never alerted");

        var lost = withManualOnly();lost.c.soc=41;lost.c.charging=0;lost.controller.setManualEnabled(true,lost.results.adder);lost.reply(true);lost.reply(true);lost.reply(false);
        check(lost.results.get(0) != nil && lost.results.get(0).contains("not confirmed") && !lost.controller.view().manualEnabled,"an unconfirmed ON is reported and not shown as armed");
        lost.c.wireStart=lost.sentTime/1000+lost.sentOffset;lost.c.enabled=1;lost.controller.observe();
        check(lost.controller.view().manualEnabled && lost.controller.diagnostics()!.mode == 1,"the scooter reading back Volt's start with ON is tracked as Volt's schedule");
        pastStart(lost,41);check(lost.controller.view().missed != nil && lost.controller.view().missed!.armedSoc == 41,"a start missed after a lost ON confirmation is still reported");
        var lostLate = withManualOnly();lostLate.c.soc=41;lostLate.c.charging=0;lostLate.controller.setManualEnabled(true,lostLate.results.adder);lostLate.reply(true);lostLate.reply(true);lostLate.reply(false);
        lostLate.c.wireStart=lostLate.sentTime/1000+lostLate.sentOffset;lostLate.c.enabled=1;pastStart(lostLate,41);
        check(lostLate.controller.view().missed != nil,"first seen after its start (the next morning), a lost-ON schedule that never charged is reported");
        var lostOff = withManualOnly();lostOff.c.soc=41;lostOff.c.charging=0;lostOff.controller.setManualEnabled(true,lostOff.results.adder);lostOff.reply(true);lostOff.reply(true);lostOff.reply(false);
        lostOff.c.wireStart=lostOff.sentTime/1000+lostOff.sentOffset;lostOff.c.enabled=0;pastStart(lostOff,41);
        check(lostOff.controller.view().missed == nil && !lostOff.controller.view().manualEnabled,"a lost ON the scooter did not apply stays untracked and quiet");
        var movedOn = manualAt41();movedOn.c.wireStart=moved/1000-6*3600;movedOn.c.now=isoTime("2026-10-20T08:00:00Z");movedOn.controller.observe();pastStart(movedOn,41);
        movedOn.c.now=moved+180_000;movedOn.controller.observe();
        check(movedOn.controller.view().missed == nil,"a start edited on the scooter is never adopted as Volt's");

        var v3 = manualAt41();var old = legacyRecord(v3.saved.get("owner-A"),13,"3");var decoded = ChargeScheduleController.decode(old);
        check(decoded.mode == 1 && decoded.armedSoc == -1 && decoded.alert == 0 && decoded.outcome == 0,"version 3 records still decode, with no arming battery level");
        v3.saved.put("owner-A",old);v3.recreate();pastStart(v3,41);check(v3.controller.view().missed == nil && !v3.controller.view().manualEnabled,"an upgraded schedule retires quietly");
        var encoded = missed.saved.get("owner-A");check(encoded.startsWith("5|") && encoded.components(separatedBy: "|").length == 30,"version 5 record");
        var fromV4 = ChargeScheduleController.decode(legacyRecord(encoded,24,"4"));
        check(fromV4.outcome == ChargeScheduleController.Outcome.missed.ordinal && fromV4.outcomeArmedSoc == 41 && fromV4.alert == missed.controller.diagnostics()!.alert && fromV4.testOutcome == 0,
                "a version 4 record from #129 keeps its missed-start evidence and has no test");
        var v4bad = legacyRecord(encoded,24,"4").components(separatedBy: "|");v4bad[23]="maybe";check(ChargeScheduleController.decode((v4bad).joined(separator: "|")).outcome == 0,"invalid version 4 field rejected");
        check(ChargeScheduleController.decode(legacyRecord(encoded,30,"4")).outcome == 0 && ChargeScheduleController.decode(legacyRecord(encoded,24,"5")).outcome == 0,"field counts must match their version");
        var active = "5|1|" + encoded!.dropFirst(4);check(ChargeScheduleController.decode(active).mode == 1,"fixture: the record is otherwise valid");
        for field in [13,14,15,16,17,18,19,20,21,22,23] {
            var v = active.components(separatedBy: "|");v[field]=field == 13 || field == 17 || field == 22 ? "101" : field == 23 ? "maybe" : "9999999999999999";
            check(ChargeScheduleController.decode((v).joined(separator: "|")).mode == 0,"invalid version 5 field \(field) rejected");
        }
        var alert = active.components(separatedBy: "|");alert[21]="3";check(ChargeScheduleController.decode((alert).joined(separator: "|")).mode == 0,"unknown alert state rejected");
        var outcome = active.components(separatedBy: "|");outcome[14]=String(ChargeScheduleController.Outcome.allCases.count);check(ChargeScheduleController.decode((outcome).joined(separator: "|")).mode == 0,"unknown outcome rejected");
        var empty = Rig();empty.c.scope="";check(empty.controller.diagnostics() == nil,"no scooter, no schedule record");
    }

    /**
     * The gate's answer while the status is stale :  the service fills toggleReason and timeReason from BleController's
     * decisions, which refuse every write then (CapabilityResolver NOT_CONNECTED).
     */
    let GATE = "Connect your scooter to change this";
    /**
     * Just after a wake (or the first seconds back in sight) :  the same live connection (linked), a status not fresh enough
     * to write (not ready), the gate refusing, and readings from before the sleep no longer live, the settings report too.
     * #418's service context.
     */
    func woken(_ r: RigImpl) {r.c.ready=false;r.c.linked=true;r.c.settingsLive=false;r.c.toggleReason=GATE;r.c.timeReason=GATE;r.c.charging=nil;r.c.soc=nil;r.c.target=nil;r.c.enabled=nil;r.c.wireStart=nil;r.c.estimateMinutes=nil;}
    /** The fresh status after it :  ready again, readings live. */
    func fresh(_ r: RigImpl, _ enabled: Int?, _ wire: Int64?) {r.c.ready=true;r.c.settingsLive=true;r.c.toggleReason=nil;r.c.timeReason=nil;r.c.charging=1;r.c.soc=79;r.c.target=100;r.c.estimateMinutes=90;r.c.enabled=enabled;r.c.wireStart=wire;}

    /**
     * #418 round 4 :  every use of the context's connection answer, with linked (the same live connection) and ready (can
     * write now) apart, as just after a wake. Each decision to send, each blocked reason and the send-or-save choice asks
     * ready; whether work in flight carries on, and whether readings are looked at, asks linked (readings carry their
     * own freshness). "One answer" is fde6403f's service, which gave ready = linked() :  the gate then refused.
     */
    func linkedNotReady() {
        // setDoneTime (the finding) :  with an active plan, a stale status saves the time for the next plan, as offline.
        var active = Rig();active.arm();var start: Int64 = active.controller.view().startWallMs,deadline=active.controller.view().doneByWallMs;var wire: Int64 = active.c.wireStart!;var commands: Int = active.writes.size();
        woken(active);
        check(active.controller.view().timeBlockedReason == nil,"the picker stays available just after a wake");
        active.controller.setDoneTime(9,30,active.results.adder);
        check(active.results.get(1) == nil && active.controller.view().doneByMinuteOfDay == 570 && active.writes.size() == commands,"just after a wake an edit to an active Done by is saved, nothing sent \(active.results)");
        check(active.controller.view().doneByEnabled && active.controller.view().startWallMs == start && active.controller.view().doneByWallMs == deadline,"and the plan on the scooter is left as it is");
        fresh(active,1,wire);active.c.charging=1;
        active.controller.setDoneTime(10,0,active.results.adder);
        check(active.writes.size() == commands+1 && active.writes.get(commands).equals("clock"),"on a fresh status the next edit reprograms the scooter");
        var one = Rig();one.arm();var sent: Int = one.writes.size();
        woken(one);one.c.ready=true;// fde6403f :  ready = linked(), the gate still refuses
        one.controller.setDoneTime(9,30,one.results.adder);
        check(GATE.equals(one.results.get(1)) && one.controller.view().doneByMinuteOfDay == 480 && one.writes.size() == sent,"one answer chose a write the gate refused, and the time was lost \(one.results)");

        // Blocked reasons and every other send :  ready. Nothing is attempted while the status is stale, even with a fresh charging reading.
        var blocked = Rig();woken(blocked);blocked.c.charging=1;blocked.c.soc=79;blocked.c.target=100;blocked.c.estimateMinutes=90;blocked.c.enabled=0;
        var v = blocked.controller.view();
        check("Connect the scooter first".equals(v.manualBlockedReason) && "Connect the scooter first".equals(v.manualTimeBlockedReason)
                 && "Connect the scooter first".equals(v.doneByBlockedReason) && "Connect the scooter first".equals(v.testBlockedReason),"every blocked reason asks ready \(String(describing: v.manualBlockedReason)) \(String(describing: v.doneByBlockedReason)) \(String(describing: v.testBlockedReason))");
        check(v.chargerConnected,"while a fresh charging reading on the live connection still shows the charger");
        blocked.controller.setDoneEnabled(true,blocked.results.adder);
        blocked.controller.setManualEnabled(true,blocked.results.adder);
        blocked.controller.setManualStart(blocked.c.now+3_600_000,blocked.results.adder);
        check(blocked.controller.startTest(tested.adder) != nil,"a schedule test does not start");
        check(blocked.writes.isEmpty() && blocked.results.size() == 3 && !blocked.results.contains(nil) && !blocked.controller.busy(),"Done by, Scheduled charging and Charge start send nothing \(blocked.results)");
        var off = Rig();off.arm();var before: Int = off.writes.size();woken(off);off.controller.setDoneEnabled(false,off.results.adder);
        check(off.writes.size() == before && "Connect the scooter first".equals(off.results.get(1)) && off.controller.view().doneByEnabled,"turning a plan off sends nothing either, and keeps it");
        var missed = manualAt41();pastStart(missed,41);var was: Int = missed.writes.size();woken(missed);missed.controller.turnOffMissed(missed.results.adder);
        check(missed.writes.size() == was && missed.results.get(missed.results.size()-1) != nil,"a missed start's Turn off sends nothing");

        // Work in flight :  linked. A merely stale status neither interrupts it nor stops its next step.
        var flight = Rig();flight.enable();check(flight.writes.equals(["clock"]),"in flight");
        woken(flight);flight.controller.observe();
        check(flight.controller.busy() && flight.results.isEmpty(),"a stale status does not interrupt a change in flight");
        fresh(flight,0,nil);flight.reply(true);
        check(flight.writes.equals(["clock","time"]),"its next step goes out on the fresh status");
        flight.c.wireStart=flight.sentTime/1000+flight.sentOffset;flight.reply(true);
        check(flight.writes.size() == 3 && flight.writes.get(2).equals("on"),"and the next");
        fresh(flight,1,flight.sentTime/1000+flight.sentOffset);flight.c.charging=0;flight.reply(true);
        check(flight.results.size() == 1 && flight.results.get(0) == nil && flight.controller.view().doneByEnabled,"completed across the stale spell");
        // A step confirmed while the readings are stale never arms on them :  it stops, with nothing more sent (as before #418).
        var blind = Rig();blind.enable();blind.reply(true);check(blind.writes.equals(["clock","time"]),"time in flight");
        woken(blind);blind.reply(true);
        check(blind.writes.size() == 2 && blind.results.size() == 1 && blind.results.get(0) != nil && !blind.controller.busy(),"a time confirmed on stale readings does not switch on blind \(blind.results)");
        var lost = Rig();lost.enable();lost.c.ready=false;lost.c.linked=false;lost.controller.observe();
        check(lost.results.size() == 1 && lost.results.get(0) != nil && !lost.controller.busy(),"a lost connection still interrupts");
        var running = testingRig();var testStart: Int64 = running.sentTime;woken(running);at(running,testStart-100_000,nil);
        check(running.controller.testing() && tested.isEmpty() && running.writes.isEmpty(),"a running schedule test is not interrupted by a stale status");

        // Looking at readings :  linked, each reading by its own freshness.
        var target = Rig();target.arm();woken(target);target.c.soc=100;target.c.target=100;target.c.settingsLive=true;target.controller.observe();
        check(!target.controller.view().doneByEnabled && "Charge target reached".equals(target.controller.view().status),"a fresh reading on the live connection still retires a plan");
        var still = Rig();still.arm();var planned: Int64 = still.controller.view().startWallMs;var stillWire: Int64 = still.c.wireStart!;woken(still);
        check(still.controller.startStillPlanned("owner-A",planned),"stale readings: the claim stands");
        still.c.enabled=0;still.c.wireStart=stillWire;still.c.settingsLive=true;
        check(!still.controller.startStillPlanned("owner-A",planned),"a fresh OFF beside the plan's time retires the claim");
        var d = still.controller.diagnostics()!;
        check(d.readEnabled != nil && d.readEnabled == 0 && d.readWireStart != nil && d.readWireStart == stillWire,"diagnostics report the fresh readings");
        woken(still);d=still.controller.diagnostics()!;
        check(d.readEnabled == nil && d.readWireStart == nil,"and none from before the wake");
        // ready implies linked :  a driver that sets only ready (every older driver) means both.
        var old = Rig();check(!old.c.linked && old.c.ready,"fixture: an older driver");old.enable();old.controller.observe();
        check(old.controller.busy() && old.writes.equals(["clock"]),"ready alone keeps work in flight");
    }

    /**
     * #418 round 5 :  a live battery level beside a settings report that is not live (just after a wake :  the level comes
     * from 0x72 replies and 0x90 reports, the limit only from the 0x70 status). No outcome is judged against the plan's
     * saved target until the settings report is live again. 4164feba retired a plan at 85 as "Charge target reached" on
     * a limit that may have been raised meanwhile, and a retired plan is never taken up again.
     */
    func staleSettings() {
        // The finding :  a plan at 85, a live level of 85, the settings stale. The plan waits.
        var wait = Rig();wait.c.target=85;wait.c.estimateMinutes=20;wait.arm();
        woken(wait);wait.c.charging=1;wait.c.soc=85;wait.controller.observe();
        check(wait.controller.view().doneByEnabled && wait.controller.view().status.isEmpty,"a stale limit never retires the plan (4164feba did) "+wait.controller.view().status);
        // The settings report live and the limit unchanged :  retired, as before.
        wait.c.settingsLive=true;wait.c.target=85;wait.controller.observe();
        check(!wait.controller.view().doneByEnabled && "Charge target reached".equals(wait.controller.view().status)
                 && wait.controller.diagnostics()!.outcome == ChargeScheduleController.Outcome.targetReached,"retired once the live settings show the limit unchanged");
        // A raised limit arriving live is followed :  the start kept, the obsolete Done by dropped, nothing retired.
        var raised = Rig();raised.c.target=85;raised.c.estimateMinutes=20;raised.arm();var start: Int64 = raised.controller.view().startWallMs;
        woken(raised);raised.c.charging=1;raised.c.soc=85;raised.controller.observe();
        raised.c.settingsLive=true;raised.c.target=100;raised.controller.observe();
        var v = raised.controller.view();
        check(!v.doneByEnabled && v.manualEnabled && v.startWallMs == start && "Charge limit changed; update Charge done by".equals(v.status),"a raised limit is followed, not taken as reached "+v.status);
        // A model with no limit reading :  target is nil even while the settings are live, and the plan's target is 100.
        var none = withManualOnly();none.c.target=nil;none.controller.setManualEnabled(true,none.results.adder);none.reply(true);none.reply(true);none.c.enabled=1;none.reply(true);
        check(none.results.get(0) == nil && none.controller.view().manualEnabled,"armed on a model with no limit reading");
        woken(none);none.c.charging=1;none.c.soc=100;none.controller.observe();
        check(none.controller.view().manualEnabled,"no limit reading, stale settings: waits");
        none.c.settingsLive=true;none.controller.observe();
        check(!none.controller.view().manualEnabled && "Charge target reached".equals(none.controller.view().status),"no limit reading, live settings: retired at 100");
        // The same class past the start :  missed against passed is not decided on a stale limit. Here it was lowered unseen
        // below the level, so the charger stopped at it :  not a missed start.
        var low = manualAt41();low.c.now=isoTime("2026-10-20T11:02:00Z");low.c.sampleMs+=6*3600_000;
        woken(low);low.c.charging=0;low.c.soc=41;low.controller.observe();
        check(low.controller.view().manualEnabled && low.controller.view().missed == nil,"stale settings: no missed start yet (4164feba raised one)");
        low.c.settingsLive=true;low.c.target=40;low.c.enabled=1;low.controller.observe();
        check(!low.controller.view().manualEnabled && low.controller.view().missed == nil && "Charge target reached".equals(low.controller.view().status),"the live limit says it was reached "+low.controller.view().status);
    }

    /**
     * #418 round 6 (finding 3) :  a charging start seen while the settings are stale is kept. A plan armed at 84% under an
     * 85% limit; the limit raised unseen in a sleep; after the start, 85% and charging arrive before the next status, then
     * charging stops. 702153ba returned before recording the start, and the live pass called the charge a missed start.
     */
    func startSeenStale() {
        var r = withManualOnly();r.c.soc=84;r.c.target=85;r.c.charging=0;r.controller.setManualEnabled(true,r.results.adder);r.reply(true);r.reply(true);r.c.enabled=1;r.reply(true);
        check(r.results.get(0) == nil && r.controller.view().manualEnabled,"armed at 84% under an 85% limit");
        var wire: Int64 = r.c.wireStart!;
        woken(r);r.c.now=isoTime("2026-10-20T11:01:00Z");r.c.charging=1;r.c.soc=85;r.controller.observe();
        check(r.controller.view().manualEnabled && r.controller.view().status.isEmpty,"stale settings: nothing decided");
        r.c.now=isoTime("2026-10-20T11:03:00Z");r.c.charging=0;r.controller.observe();
        check(r.controller.view().manualEnabled,"still nothing while they stay stale");
        r.c.ready=true;r.c.settingsLive=true;r.c.target=90;r.c.enabled=1;r.c.wireStart=wire;r.c.toggleReason=nil;r.c.timeReason=nil;r.controller.observe();
        var v = r.controller.view();
        check(v.missed == nil && !v.manualEnabled && "Scheduled start has passed".equals(v.status),"the start seen on stale settings is kept: not a missed start (702153ba raised one) "+v.status);
    }

    /** A test armed on a scooter with a manual Charge start preference (11 : 00Z), ON confirmed and still charging. */
    let tested = JList<ChargeScheduleController.TestResult>()
    @discardableResult func testingRig() -> RigImpl {
        var r = withManualOnly();tested.clear();
        check(r.controller.startTest(tested.adder) == nil,"the test starts");check(r.controller.testing() && r.controller.view().testPhase == ChargeScheduleTest.Phase.arming,"arming");
        check(r.writes.equals(["clock"]),"the usual transaction: clock first");r.reply(true);
        check(r.writes.get(1).equals("time") && r.sentTime == isoTime("2026-10-20T05:02:00Z") && r.sentTime == ChargeScheduleTest.start(r.c.now),"time second: two minutes ahead, a whole minute");
        r.c.wireStart=r.sentTime/1000+r.sentOffset;r.reply(true);check(r.writes.get(2).equals("on"),"ON last");r.c.enabled=1;r.reply(true);
        var v = r.controller.view();
        check(v.testPhase == ChargeScheduleTest.Phase.pausing && v.testStartWallMs == r.sentTime && tested.isEmpty(),"armed, waiting for the pause");
        check(v.manualEnabled && v.manualStartWallMs == isoTime("2026-10-20T11:00:00Z"),"tracked as a Volt manual intention, the owner's preference untouched");
        check(v.manualBlockedReason.equals("Wait for the schedule test to finish") && v.doneByBlockedReason.equals("Wait for the schedule test to finish") && v.testBlockedReason == nil,"other schedule controls wait for the test");
        r.writes.clear();return r;
    }
    func at(_ r: RigImpl, _ wall: Int64, _ charging: Int?) {r.c.sampleMs+=wall-r.c.now;r.c.now=wall;r.c.charging=charging;r.controller.observe();}
    /** OFF, then the 11 : 00Z preference restored (clock and time), never ON. */
    func cleanup(_ r: RigImpl, _ message: String) {
        check(r.writes.equals(["off"]),message+": the verdict sends OFF first");r.c.enabled=0;r.reply(true);
        check(r.writes.equals(["off","clock"]),message+": then restores the clock");r.reply(true);
        check(r.writes.get(2).equals("time") && r.sentTime == isoTime("2026-10-20T11:00:00Z"),message+": and the owner's Charge start");r.c.wireStart=r.sentTime/1000+r.sentOffset;r.reply(true);
        var v = r.controller.view();
        check(r.writes.size() == 3 && !r.controller.testing() && !r.controller.busy() && !v.manualEnabled && !v.doneByEnabled && v.manualStartWallMs == isoTime("2026-10-20T11:00:00Z"),message+": schedule off, preference kept, test over");
        check(tested.size() == 1 && tested.get(0).scheduleOff && tested.get(0).cleanup == nil,message+": one clean result");
    }
    func scheduleTests() {
        var start: Int64 = isoTime("2026-10-20T05:02:00Z");
        var offFails = testingRig();at(offFails,start-110_000,0);at(offFails,start+6_000,1);check(offFails.writes.equals(["off"]),"verdict sends OFF");offFails.reply(false);
        offFails.recreate();at(offFails,start+130_000,0);offFails.c.soc=79;offFails.controller.observe();
        check(offFails.controller.view().missed == nil,"a resume the test saw is never later called a missed start, even after a failed OFF and a restart");
        var lostOff = testingRig();at(lostOff,start-110_000,0);at(lostOff,start+6_000,1);lostOff.c.generation += 1;lostOff.controller.observe();lostOff.c.generation -= 1;
        lostOff.recreate();at(lostOff,start+130_000,0);
        check(lostOff.controller.view().missed == nil,"nor after the link drops while OFF is pending");
        var earlyResume = testingRig();at(earlyResume,start-110_000,0);at(earlyResume,start-20_000,1);earlyResume.reply(false);earlyResume.recreate();at(earlyResume,start+130_000,0);
        check(earlyResume.controller.view().missed == nil,"a resume inside the early pass window counts as the start too");
        var pass = testingRig();at(pass,start-110_000,1);at(pass,start-100_000,0);check(pass.controller.view().testPhase == ChargeScheduleTest.Phase.waiting && pass.writes.isEmpty(),"paused: waiting for the start");
        at(pass,start-40_000,0);check(pass.controller.view().manualEnabled && pass.writes.isEmpty(),"a long pause before the start is not a missed start or anything else");
        at(pass,start+6_000,1);cleanup(pass,"pass");
        var result = tested.get(0);
        check(result.outcome == ChargeScheduleTest.Outcome.passed && result.offsetSeconds == 6 && result.paused && result.startWallMs == start && result.failure == nil,"pass with its measured offset");
        var d = pass.controller.diagnostics()!;
        check(d.testOutcome == ChargeScheduleTest.Outcome.passed && d.testOffsetSeconds == 6 && d.testPaused && d.testScheduleOff == 1 && d.testWallMs == isoTime("2026-10-20T05:00:00Z") && d.testStartWallMs == start,"diagnostics keep the last test");
        check(d.outcome == ChargeScheduleController.Outcome.turnedOff && d.alert == 0,"the test's intention ended turned off, without an alert");
        pass.recreate();check(pass.controller.view().lastTest == ChargeScheduleTest.Outcome.passed && pass.controller.view().lastTestOffsetSeconds == 6,"the last test survives a restart");
        at(pass,start+600_000,0);check(pass.controller.view().missed == nil && pass.writes.size() == 3,"nothing follows a finished test");

        var early = testingRig();at(early,start-110_000,0);at(early,start-95_000,1);cleanup(early,"early");
        check(tested.get(0).outcome == ChargeScheduleTest.Outcome.resumedEarly && tested.get(0).offsetSeconds == -95,"an early resume reports how early");
        var noPause = testingRig();at(noPause,isoTime("2026-10-20T05:00:30Z"),1);check(noPause.writes.isEmpty(),"charging inside the pause window");
        at(noPause,isoTime("2026-10-20T05:01:00Z"),1);cleanup(noPause,"no pause");
        check(tested.get(0).outcome == ChargeScheduleTest.Outcome.noPause && !tested.get(0).paused && tested.get(0).offsetSeconds == nil,"never paused");

        var noResume = testingRig();at(noResume,start-100_000,0);for t in stride(from: start-80_000, to: start+300_000, by: 20_000) {at(noResume,t,0);}
        check(noResume.writes.isEmpty() && noResume.controller.view().missed == nil,"through the grace period a running test raises no missed-start alert");
        at(noResume,start+300_000,0);cleanup(noResume,"no resume");check(tested.get(0).outcome == ChargeScheduleTest.Outcome.noResume && tested.get(0).paused,"paused, never resumed");
        check(noResume.controller.view().missed == nil,"OFF confirmed: no missed-start alert follows");

        var offFailed = testingRig();at(offFailed,start-100_000,0);at(offFailed,start+300_000,0);check(offFailed.writes.equals(["off"]),"OFF sent");offFailed.reply(false);
        result=tested.get(0);check(result.outcome == ChargeScheduleTest.Outcome.noResume && !result.scheduleOff && result.cleanup.startsWith("Schedule cancellation was not confirmed") && !offFailed.controller.testing(),"an unconfirmed OFF is reported plainly");
        check(offFailed.writes.size() == 1 && offFailed.controller.diagnostics()!.testScheduleOff == 0,"nothing restored without OFF");
        at(offFailed,start+310_000,0);var missed = offFailed.controller.view().missed;
        check(missed != nil && missed!.test && missed!.startWallMs == start,"the tracked intention then raises the missed-start alert");
        offFailed.controller.turnOffMissed(offFailed.results.adder);check(offFailed.writes.get(1).equals("off"),"Turn off schedule sends OFF");offFailed.c.enabled=0;offFailed.reply(true);offFailed.reply(true);
        check(offFailed.writes.get(3).equals("time") && offFailed.sentTime == isoTime("2026-10-20T11:00:00Z"),"turning off a test's missed start restores the Charge start too");

        var cancel = testingRig();at(cancel,start-100_000,0);cancel.controller.cancelTest();cleanup(cancel,"cancel");check(tested.get(0).outcome == ChargeScheduleTest.Outcome.cancelled,"cancelled");
        var cancelArming = withManualOnly();tested.clear();cancelArming.controller.startTest(tested.adder);cancelArming.controller.cancelTest();cancelArming.reply(true);cancelArming.reply(true);cancelArming.c.enabled=1;cancelArming.reply(true);
        cancelArming.writes.subList(0,3).clear();cleanup(cancelArming,"cancel while arming");check(tested.get(0).outcome == ChargeScheduleTest.Outcome.cancelled,"a cancel while arming ends once ON is confirmed");

        var dropped = testingRig();at(dropped,start-100_000,0);dropped.c.generation += 1;at(dropped,start-90_000,0);
        result=tested.get(0);check(result.outcome == ChargeScheduleTest.Outcome.interrupted && !result.scheduleOff && result.cleanup == nil && dropped.writes.isEmpty() && !dropped.controller.testing(),"a new session interrupts without sending anything");
        check(dropped.controller.view().manualEnabled && dropped.controller.diagnostics()!.testScheduleOff == nil,"the interrupted test stays a tracked intention");
        at(dropped,start+130_000,0);check(dropped.controller.view().missed != nil && dropped.controller.view().missed!.test && dropped.writes.isEmpty(),"on reconnect its missed start is alerted, with no command sent");
        var away = testingRig();away.c.ready=false;at(away,start-100_000,nil);check(tested.get(0).outcome == ChargeScheduleTest.Outcome.interrupted && away.writes.isEmpty(),"a disconnect interrupts");
        var closed = testingRig();closed.controller.cancel();check(tested.get(0).outcome == ChargeScheduleTest.Outcome.interrupted && closed.writes.isEmpty() && !closed.controller.testing(),"Volt closing interrupts");
        var armingDrop = withManualOnly();tested.clear();armingDrop.controller.startTest(tested.adder);armingDrop.c.generation += 1;armingDrop.reply(true);
        check(tested.size() == 1 && tested.get(0).outcome == ChargeScheduleTest.Outcome.interrupted && armingDrop.writes.size() == 1,"a new session while arming stops it there");
        var running = testingRig();running.saved.put("owner-A",running.saved.get("owner-A"));var record = ChargeScheduleController.encode(ChargeScheduleController.decode(running.saved.get("owner-A")));
        check(ChargeScheduleController.decode(running.saved.get("owner-A")).testOutcome == ChargeScheduleTest.Outcome.interrupted.ordinal,"a running test found on load was cut off by the process ending");
        check(record.components(separatedBy: "|").length == 30,"version 5 record carries the test");

        var clockFailed = withManualOnly();tested.clear();clockFailed.controller.startTest(tested.adder);clockFailed.reply(false);
        check(tested.get(0).outcome == ChargeScheduleTest.Outcome.notStarted && tested.get(0).failure.startsWith("Could not set the scooter clock") && clockFailed.writes.size() == 1,"a refused clock changed nothing, so nothing is undone");
        var timeFailed = withManualOnly();tested.clear();timeFailed.controller.startTest(tested.adder);timeFailed.reply(true);timeFailed.reply(false);timeFailed.writes.subList(0,2).clear();cleanup(timeFailed,"unconfirmed time");
        check(tested.get(0).outcome == ChargeScheduleTest.Outcome.notStarted && tested.get(0).failure != nil,"an unconfirmed time is undone and reported");
        var onFailed = withManualOnly();tested.clear();onFailed.controller.startTest(tested.adder);onFailed.reply(true);onFailed.reply(true);onFailed.reply(false);onFailed.writes.subList(0,3).clear();cleanup(onFailed,"unconfirmed ON");

        var nativeTime = Rig();var nativeStart: Int64 = isoTime("2026-10-20T13:00:00Z");nativeTime.c.wireStart=nativeStart/1000-6*3600;tested.clear();
        nativeTime.controller.startTest(tested.adder);nativeTime.reply(true);nativeTime.reply(true);nativeTime.c.enabled=1;nativeTime.reply(true);nativeTime.writes.clear();
        at(nativeTime,start-100_000,0);at(nativeTime,start,1);nativeTime.reply(true);nativeTime.reply(true);
        check(nativeTime.sentTime == nativeStart && nativeTime.controller.view().manualStartWallMs == nativeStart,"a native time set elsewhere is restored as the preference");nativeTime.reply(true);
        var none = Rig();tested.clear();none.controller.startTest(tested.adder);none.reply(true);none.reply(true);none.c.enabled=1;none.reply(true);none.writes.clear();
        at(none,start-100_000,0);at(none,start,1);none.reply(true);
        check(none.writes.equals(["off"]) && tested.get(0).scheduleOff && none.controller.view().manualStartWallMs == 0,"without a preference only OFF is sent and none is invented");

        var gate = Rig();gate.c.wholeHours=true;check("Not available on this model".equals(gate.controller.startTest(tested.adder)) && gate.writes.isEmpty(),"other models schedule whole hours only");
        gate.c.wholeHours=false;gate.c.charging=0;check("Connect a charger first".equals(gate.controller.view().testBlockedReason),"needs charging now");
        gate.c.charging=nil;check("Connect a charger first".equals(gate.controller.view().testBlockedReason),"needs a fresh charging reading");
        gate.c.charging=1;gate.c.soc=100;check("Battery is already at its charge limit".equals(gate.controller.view().testBlockedReason),"needs room below the limit");
        gate.c.soc=nil;check("Wait for fresh charging readings".equals(gate.controller.view().testBlockedReason),"needs a fresh battery level");
        gate.c.soc=79;gate.c.ready=false;check("Connect the scooter first".equals(gate.controller.view().testBlockedReason),"needs the scooter");
        gate.c.ready=true;gate.c.enabled=1;check("Turn off Scheduled charging first".equals(gate.controller.view().testBlockedReason),"not over a schedule that is on");
        gate.c.enabled=0;gate.c.timeReason="Charge start isn't available";check("Charge start isn't available".equals(gate.controller.view().testBlockedReason),"needs the charge start control");
        gate.c.timeReason=nil;check(gate.controller.view().testBlockedReason == nil,"ready to test");
        gate.arm();gate.c.charging=1;check("Turn off Charge done by first".equals(gate.controller.view().testBlockedReason),"not over Charge done by");
        var busy = Rig();busy.enable();check("Wait for the current change to finish".equals(busy.controller.startTest(tested.adder)),"not during another change");
        var twice = testingRig();check("Wait for the schedule test to finish".equals(twice.controller.startTest(tested.adder)) && twice.writes.isEmpty(),"one test at a time");
        var limit = testingRig();at(limit,start-100_000,0);limit.c.soc=100;at(limit,start-90_000,0);check(limit.writes.equals(["off"]),"a charge limit reached mid-test still ends with OFF");

        var v = pass.saved.get("owner-A").components(separatedBy: "|");
        for field in [24,25,26,27,28,29] {var bad = v;bad[field]=field == 27 ? "99" : field == 28 ? "2" : field == 29 ? "maybe" : "-1";
            check(ChargeScheduleController.decode((bad).joined(separator: "|")).testWall == 0,"invalid test field \(field) rejected");}
    }
    /** Report diagnostics' journal :  what it hears, the result ids and interruption reasons; it never changes what is sent. */
    /// Java's Heard: a journal recording each operation as "OP RESULT [why] [test outcome] [test]" and each saved record.
    final class Heard: ChargeScheduleController.Journal {
        let ops = JList<String>(); let saved = JList<ChargeScheduleController.Diagnostics>()
        func saved(_ scope: String, _ d: ChargeScheduleController.Diagnostics) { saved.add(d) }
        func operation(_ scope: String, _ op: ChargeScheduleController.Op, _ result: ChargeScheduleController.Result, _ why: ChargeScheduleController.Interruption?,
                       _ ms: Int64, _ testWall: Int64, _ t: ChargeScheduleTest.Outcome?) {
            ops.add(op.rawValue + " " + result.rawValue + (why == nil ? "" : " " + why!.rawValue) + (t == nil ? "" : " " + t!.rawValue) + (testWall > 0 ? " test" : ""))
        }
        func last() -> String { ops.isEmpty() ? "" : ops.get(ops.size() - 1) }
    }
    /// Java's journal() test, without its ChargeEvidence block (Android's diagnostics file is not on the iPhone) and its
    /// throwing journal (a Swift journal cannot throw).
    func testJournalCases() {
        let r = Rig(); let h = Heard(); r.controller.journal(h); r.arm()
        check(h.last() == "DONE_BY_ON OK" && !h.saved.isEmpty() && h.saved.get(h.saved.size() - 1).mode == 2, "an armed plan: its record and its OK")
        r.controller.setManualEnabled(true, r.results.adder); check(h.last() == "MANUAL_ON BLOCKED_DISABLE_DONE_BY", "a blocked control records its reason id")
        r.controller.setDoneTime(9, 0, r.results.adder); r.c.generation += 1; r.controller.observe()
        check(h.last() == "DONE_BY_TIME INTERRUPTED GENERATION_CHANGED", "an interrupted change says the connection changed")
        let zone = Rig(); let hz = Heard(); zone.controller.journal(hz); zone.enable(); zone.c.zone = tz("Europe/Lisbon"); zone.reply(true)
        check(hz.last() == "DONE_BY_ON INTERRUPTED TIME_ZONE_CHANGED", "or that the time zone changed")
        let lost = Rig(); let hl = Heard(); lost.controller.journal(hl); lost.enable(); lost.c.ready = false; lost.controller.observe()
        check(hl.last() == "DONE_BY_ON INTERRUPTED LINK_NOT_READY", "or that the link stopped being ready")
        let failed = Rig(); let hf = Heard(); failed.controller.journal(hf); failed.enable(); failed.reply(false)
        check(hf.last() == "DONE_BY_ON CLOCK_FAILED", "a failed step names itself")
        let ended = Rig(); let he = Heard(); ended.controller.journal(he); ended.enable(); ended.controller.cancel(.serviceEnded)
        check(he.last() == "DONE_BY_ON INTERRUPTED SERVICE_ENDED" && ended.results.isEmpty(), "cancel records the pending change, still without answering it")
        tested.clear(); let t = withManualOnly(); let ht = Heard(); t.controller.journal(ht); let start = isoTime("2026-10-20T05:02:00Z")
        check(t.controller.startTest(tested.adder) == nil, "test starts"); t.reply(true); t.c.wireStart = t.sentTime / 1000 + t.sentOffset; t.reply(true); t.c.enabled = 1; t.reply(true)
        check(ht.ops.contains("TEST_START OK test"), "the test's arming, tied to the test")
        at(t, start - 110_000, 0); t.c.now = start - 60_000; t.c.charging = nil; t.controller.observe()
        check(ht.last() == "TEST_END INTERRUPTED READINGS_STALE INTERRUPTED test", "stale readings: why the test was cut off")
        tested.clear(); let clock = withManualOnly(); let hc = Heard(); clock.controller.journal(hc)
        _ = clock.controller.startTest(tested.adder); clock.reply(true); clock.c.wireStart = clock.sentTime / 1000 + clock.sentOffset; clock.reply(true); clock.c.enabled = 1; clock.reply(true)
        clock.c.mono = 1_000_000; at(clock, start - 110_000, 0); clock.c.mono = 1_001_000; at(clock, start - 100_000, 0)
        check(hc.last() == "TEST_END INTERRUPTED PHONE_CLOCK_CHANGED INTERRUPTED test", "a phone clock change, not the scooter")
        tested.clear(); let busy = withManualOnly(); let hb = Heard(); busy.controller.journal(hb); _ = busy.controller.startTest(tested.adder)
        check(busy.controller.startTest(tested.adder) != nil && hb.last() == "TEST_START BLOCKED_WAIT_TEST test", "a second test waits")
        tested.clear(); let pass = withManualOnly(); let hp = Heard(); pass.controller.journal(hp); _ = pass.controller.startTest(tested.adder); pass.reply(true)
        pass.c.wireStart = pass.sentTime / 1000 + pass.sentOffset; pass.reply(true); pass.c.enabled = 1; pass.reply(true); pass.writes.clear()
        at(pass, start - 110_000, 0); at(pass, start + 6_000, 1); cleanup(pass, "journalled pass")
        check(hp.ops.contains("TEST_END OK PASSED test") && hp.last() == "TEST_CLEANUP OK test", "a verdict and its cleanup")
        tested.clear(); let pausing = withManualOnly(); let hpz = Heard(); pausing.controller.journal(hpz); _ = pausing.controller.startTest(tested.adder); pausing.reply(true)
        pausing.c.wireStart = pausing.sentTime / 1000 + pausing.sentOffset; pausing.reply(true); pausing.c.enabled = 1; pausing.reply(true); pausing.writes.clear()
        at(pausing, start - 110_000, 1); check(!hpz.saved.get(hpz.saved.size() - 1).testPaused, "charging: no pause yet"); let saves = hpz.saved.size()
        at(pausing, start - 100_000, 0); let live = pausing.controller.diagnostics()!
        check(hpz.saved.size() == saves + 1 && hpz.saved.get(saves).testPaused && live.testOutcome == .running && live.testPaused && pausing.writes.isEmpty(),
              "the pause is saved once, as seen, the test still running, nothing sent")
        at(pausing, start - 90_000, 0); check(hpz.saved.size() == saves + 1, "and not saved again while it stays paused")
        // The journal never changes behaviour: the same steps with and without one send the same writes.
        let plain = Rig(); plain.arm(); plain.controller.setDoneTime(9, 0, plain.results.adder); plain.reply(true)
        let heard = Rig(); heard.controller.journal(Heard()); heard.arm(); heard.controller.setDoneTime(9, 0, heard.results.adder); heard.reply(true)
        check(plain.writes.items == heard.writes.items && plain.results.items == heard.results.items && plain.saved.items == heard.saved.items, "a journal changes nothing")
        let quiet = Rig(); let hq = Heard(); quiet.controller.journal(hq); quiet.arm(); quiet.writes.clear()
        for i in 0..<40 {
            quiet.advance(600_000); quiet.c.charging = i % 2; quiet.c.enabled = i % 3 == 0 ? 0 : 1
            quiet.c.wireStart = i % 5 == 0 ? quiet.c.wireStart! + 60 : quiet.c.wireStart; quiet.controller.observe(); _ = quiet.controller.view()
        }
        check(quiet.writes.isEmpty(), "observing with a journal sends nothing")
    }

}
