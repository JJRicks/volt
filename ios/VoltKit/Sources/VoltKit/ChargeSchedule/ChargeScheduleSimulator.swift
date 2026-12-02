// A scripted scooter for ChargeScheduleController, with no Bluetooth: it holds the Context the controller reads (c), keeps the
// saved records in memory, records every write it is asked to send, and answers only when told (reply), so a test can
// make the scooter confirm, refuse, never answer (drop), lose the link, or change its own schedule between two writes.
// The parity cases (tests/ParityExportChargeSchedule.java) drive the same rig in Java.
import Foundation

public final class ChargeScheduleSimulator: ChargeScheduleController.Store, ChargeScheduleController.Driver, ChargeScheduleController.Journal {
    /// The records the controller saved, by scope.
    public var saved: [String: String] = [:]
    /// What the controller reads next: change it to move the clock, drop the link or change the scooter's settings.
    public var c = ChargeScheduleController.Context()
    public private(set) var controller: ChargeScheduleController!
    /// Every write asked for, in order: "clock", "time <wallMs> <offsetSeconds>", "on", "off". "OVERLAP" marks a write
    /// asked for while another was still unanswered (the controller must never do that).
    public var writes: [String] = []
    /// Journal lines: "saved <scope> <diagnostics>" and "op <scope> <OP> <RESULT> <why> <ms> <testWall> <testOutcome>".
    public var journal: [String] = []
    private var callback: ((Bool) -> Void)?
    private var sent: (() -> Void)?

    public init() { controller = ChargeScheduleController(self, self) }
    /// A new controller over the same saved records: the app's process restarted.
    public func recreate() { controller = ChargeScheduleController(self, self); callback = nil; sent = nil }
    /// Whether a write is waiting for the scooter's answer.
    public var pending: Bool { callback != nil }
    /// The scooter answers the waiting write. frameSent: the frame went out even though it failed (the time write's marker).
    /// Returns false when nothing was waiting.
    @discardableResult
    public func reply(_ ok: Bool, frameSent: Bool = false) -> Bool {
        guard let done = callback else { return false }
        let marker = sent; callback = nil; sent = nil
        if ok || frameSent { marker?() }
        done(ok)
        return true
    }
    /// The answer never comes (the link layer lost the callback).
    public func drop() { callback = nil; sent = nil }

    // Store
    public func read(_ scope: String) -> String? { saved[scope] }
    public func write(_ scope: String, _ value: String) { saved[scope] = value }
    // Driver
    public func context() -> ChargeScheduleController.Context { c }
    private func ask(_ write: String, _ completion: @escaping (Bool) -> Void) {
        if callback != nil { writes.append("OVERLAP") }
        writes.append(write); callback = completion
    }
    public func clock(_ completion: @escaping (Bool) -> Void) { ask("clock", completion) }
    public func time(_ wallMs: Int64, _ offsetSeconds: Int, _ completion: @escaping (Bool) -> Void) { ask("time \(wallMs) \(offsetSeconds)", completion) }
    public func time(_ wallMs: Int64, _ offsetSeconds: Int, sent: @escaping () -> Void, _ completion: @escaping (Bool) -> Void) {
        self.sent = sent; time(wallMs, offsetSeconds, completion)
    }
    public func enabled(_ enabled: Bool, _ completion: @escaping (Bool) -> Void) { ask(enabled ? "on" : "off", completion) }
    // Journal
    public func saved(_ scope: String, _ record: ChargeScheduleController.Diagnostics) { journal.append("saved \(scope) \(record.line)") }
    public func operation(_ scope: String, _ op: ChargeScheduleController.Op, _ result: ChargeScheduleController.Result,
                          _ why: ChargeScheduleController.Interruption?, _ durationMs: Int64, _ testWallMs: Int64, _ testOutcome: ChargeScheduleTest.Outcome?) {
        journal.append("op \(scope) \(op.rawValue) \(result.rawValue) \(why?.rawValue ?? "null") \(durationMs) \(testWallMs) \(testOutcome?.rawValue ?? "null")")
    }
}

extension ChargeScheduleController.Diagnostics {
    /// Every field in Java's declaration order, comma-separated, "null" for none (a log line; the parity cases compare it).
    public var line: String {
        func o<T>(_ v: T?) -> String { v.map { "\($0)" } ?? "null" }
        let fields: [String] = [
            "\(mode)", "\(outcomeMode)", "\(alert)", "\(armedWallMs)", "\(startWallMs)", "\(deadlineWallMs)", "\(wireStart)", "\(outcomeWallMs)",
            "\(outcomeStartWallMs)", o(clockOffsetSeconds), o(armedSoc), o(target), o(outcomeArmedSoc), o(outcomeSoc), o(outcomeEnabled), o(readEnabled),
            o(outcomeWireStart), o(readWireStart), o(readWallMs), outcome.rawValue, testOutcome.rawValue, "\(testWallMs)", "\(testStartWallMs)",
            o(testOffsetSeconds), o(testScheduleOff), "\(testPaused)", "\(started)", "\(generation)",
        ]
        return fields.joined(separator: ",")
    }
}
