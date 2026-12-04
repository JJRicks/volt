// DEBUG builds only: the wake log, for measuring on a real scooter what the app receives while it's out of sight.
// Launched with -VoltWakeLog, the app writes Documents/wake-log-<UTC>.txt: a header (build, model, the serial's last 4),
// then one line per event: UTC time with milliseconds, milliseconds since launch, the app's state, the event. Frames
// appear by command id and byte count (received) or by kind (sent), never a payload byte, a key, a full serial or an
// address. -VoltWakeHold keeps the link out of sight for this launch (a DEBUG work reason, the saved setting untouched);
// -VoltWakeQuiet <seconds> withholds polls for that long once Volt has been in the background for 20 seconds. None of it
// is in a Release build.

#if DEBUG
import Foundation

/// What Session tells the wake log (Session.wakeTap).
public protocol WakeTap: AnyObject {
    func received(cmd: Int, count: Int)
    func sent(_ kind: String)
    /// The poll starts: from its timer, or (byReply) brought forward by a status reply after the interval.
    func pollStarted(byReply: Bool)
    /// Whether this poll is withheld (WakeLog's quiet window).
    func withholdPoll() -> Bool
    func ended(_ failure: SessionFailure)
    /// Set by the session: called the moment a quiet window ends (its last withheld tick, or Volt back in front), so the
    /// silence watchdog counts from then, not from an earlier withheld tick.
    var onQuietEnd: (() -> Void)? { get set }
}

/// A sent frame's kind, never its bytes: poll (marked by Session), read, change, lock, owner-check.
public enum WakeTapKind {
    public static func of(_ frame: OutboundFrame) -> String {
        switch frame.kind {
        case .ownerCheck, .challengeReply: return "owner-check"
        case .read, .pinRead: return "read"
        case .change(let change): return change.request.feature == "lock" ? "lock" : "change"
        }
    }

    /// A failure's case name only (no associated values, so no serial or status bytes).
    public static func name(_ failure: SessionFailure) -> String {
        let text = String(describing: failure)
        return text.split(separator: "(").first.map(String.init) ?? text
    }
}

/// The launch options. All ignored in a render launch (-voltRender) and a hardware-sweep launch (-VoltHardwareSweep).
public struct WakeLogOptions: Equatable {
    public var log = false
    public var hold = false
    /// -VoltWakeQuiet <seconds>: how long polls are withheld, 0 for none.
    public var quietSeconds: Int64 = 0

    public static func parse(_ arguments: [String]) -> WakeLogOptions {
        var o = WakeLogOptions()
        if arguments.contains("-voltRender") || arguments.contains("-VoltHardwareSweep") { return o }
        o.log = arguments.contains("-VoltWakeLog")
        o.hold = arguments.contains("-VoltWakeHold")
        if let at = arguments.firstIndex(of: "-VoltWakeQuiet"), at + 1 < arguments.count,
           let seconds = Int64(arguments[at + 1]), seconds > 0 { o.quietSeconds = seconds }
        return o
    }

    public var any: Bool { log || hold || quietSeconds > 0 }
}

/// Where lines go: a file in the app, an array in tests.
public protocol WakeLogSink: AnyObject {
    /// Appends one line (flushed); false once the cap would be passed.
    func append(_ line: String) -> Bool
}

/// The wake log's rules, on injected clocks: line format, the quiet window, bg-left at most once a second.
public final class WakeLog: WakeTap {
    public enum AppState: String { case active, inactive, background }

    /// How long Volt is in the background before polls are withheld.
    public static let quietAfterMs: Int64 = 20_000
    public static let capBytes = 5 * 1024 * 1024

    private let sink: WakeLogSink?
    private let options: WakeLogOptions
    /// Milliseconds since launch (monotonic), and the wall clock's milliseconds since 1970.
    private let monoMs: () -> Int64
    private let wallMs: () -> Int64
    /// UIApplication.backgroundTimeRemaining, read only while in the background.
    private let backgroundLeft: () -> Double
    public private(set) var state: AppState = .active
    private var backgroundSinceMs: Int64?
    private var quietBeganMs: Int64?
    private var quietDone = false
    private var lastBgLeftMs: Int64?

    public init(options: WakeLogOptions, sink: WakeLogSink?, monoMs: @escaping () -> Int64, wallMs: @escaping () -> Int64,
                backgroundLeft: @escaping () -> Double) {
        self.options = options
        self.sink = options.log ? sink : nil
        self.monoMs = monoMs
        self.wallMs = wallMs
        self.backgroundLeft = backgroundLeft
    }

    /// The header: the app's build, the model, the serial's last 4 (as the hardware sweep's report).
    public func header(build: String, model: String, serial: String?) {
        let last4 = serial.map { String($0.suffix(4)) } ?? "?"
        write("volt wake log · build \(build) · model \(model.isEmpty ? "?" : model) · serial …\(last4)")
        write("columns: utc, ms since launch, app state, event")
    }

    public func setState(_ new: AppState) {
        guard new != state else { return }
        state = new
        if new == .background { backgroundSinceMs = monoMs() } else { backgroundSinceMs = nil }
        line("state \(new.rawValue)")
        bgLeft()
        // Volt back in front ends a quiet window at once: controls need a fresh status (Session refuses a change on a
        // status older than seven seconds), so the polls resume.
        if new == .active, quietBeganMs != nil { endQuiet() }
    }

    public func link(_ what: String) { event("link \(what)") }

    /// bg-left, at most once a second while in the background (a timer, and every event, ask).
    public func tick() { bgLeft() }

    // MARK: WakeTap

    public func received(cmd: Int, count: Int) { event(String(format: "rx 0x%02X %d", cmd, count)) }
    public func sent(_ kind: String) { event("tx \(kind)") }
    public func pollStarted(byReply: Bool) { event(byReply ? "poll-on-reply" : "timer") }
    public func ended(_ failure: SessionFailure) {
        lastFailure = WakeTapKind.name(failure)
        onFailure?()
    }
    /// The session's last failure's case name, for the next link line; whoever writes that line clears it.
    public var lastFailure: String?
    /// Called on each session failure (the app decides: a "link failed" line now, or a "link lost" line next).
    public var onFailure: (() -> Void)?

    /// Any line the app writes (identity, simulated session, link failed).
    public func note(_ text: String) { event(text) }

    public func withholdPoll() -> Bool {
        guard options.quietSeconds > 0, !quietDone else { return false }
        let now = monoMs()
        if let began = quietBeganMs {
            if now - began < options.quietSeconds * 1000 { return true }
            endQuiet()
            return false
        }
        guard let since = backgroundSinceMs, now - since >= WakeLog.quietAfterMs else { return false }
        quietBeganMs = now
        event("quiet begin")
        return true
    }

    private func endQuiet() {
        quietBeganMs = nil
        quietDone = true
        onQuietEnd?()
        event("quiet end")
    }

    public var onQuietEnd: (() -> Void)?

    // MARK: lines

    private func event(_ text: String) {
        bgLeft()
        line(text)
    }

    private func bgLeft() {
        guard state == .background else { return }
        let now = monoMs()
        if let last = lastBgLeftMs, now - last < 1000 { return }
        lastBgLeftMs = now
        let left = backgroundLeft()
        line(left.isFinite && left < 1e9 ? String(format: "bg-left %.1f", left) : "bg-left unlimited")
    }

    private func line(_ text: String) {
        write("\(WakeLog.utc(wallMs())) \(monoMs()) \(state.rawValue) \(text)")
    }

    private func write(_ text: String) { _ = sink?.append(text) }

    /// "2026-12-02T19:40:01.234Z"
    public static func utc(_ ms: Int64) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}

/// The app's file: appended and flushed line by line (a kill loses nothing), stopped at WakeLog.capBytes.
public final class WakeLogFile: WakeLogSink {
    public let url: URL
    private let handle: FileHandle?
    private var size: Int

    /// Set once a write fails (a full disk): logging stops quietly.
    public private(set) var failed = false

    /// Tests: an already-open handle (one that can't be written, to show a failed write stops logging quietly).
    init(url: URL, handle: FileHandle) { self.url = url; self.handle = handle; size = 0 }

    public init?(folder: URL, startedAtMs: Int64) {
        let stamp = WakeLog.utc(startedAtMs).replacingOccurrences(of: ":", with: "-")
        url = folder.appendingPathComponent("wake-log-\(stamp).txt")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        handle = try? FileHandle(forWritingTo: url)
        size = 0
        if handle == nil { return nil }
    }

    public func append(_ line: String) -> Bool {
        guard let handle, !failed else { return false }
        let data = Data((line + "\n").utf8)
        guard size + data.count <= WakeLog.capBytes else { return false }
        do { try handle.write(contentsOf: data) } catch { failed = true; return false }
        size += data.count
        return true
    }

    deinit { try? handle?.close() }
}
#endif
