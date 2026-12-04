// DiagnosticsTally.java: what the current connection's readings showed, for the report diagnostics file: each drive mode
// code the scooter reported, with the highest live speed seen in it, and whether its current carries a direction
// (PowerSign's rule). Telemetry feeds it from every accepted reading; it is cleared with the readings and whenever the
// link ends, so it covers one connection (or one simulation) and is never stored. Memory only.
import Foundation

public final class DiagnosticsTally: @unchecked Sendable {
    /// Drive mode codes kept; a scooter has a handful, so more than this is noise.
    public static let MAX_MODES = 16
    /// The report that carries the drive mode: the home report (0x90), or a simulated sample (no command).
    public static let MODE_REPORT = 0x90, SIMULATED = -1

    private struct Mode { var reports: Int64 = 0, speedReadings: Int64 = 0, topKmh: Double = -1 }
    private let lock = NSLock()
    private var order: [Int64] = []
    private var modes: [Int64: Mode] = [:]
    private var mode: Int64?
    private var modesLeftOut: Int64 = 0
    private var sign = PowerSign()
    private var signStates: Int64 = 0, currents: Int64 = 0
    private var currentTime = Int64.min, signStateTime = Int64.min

    public init() {}

    /// One accepted reading (key, number, the command it came from, its time): only drive mode (from MODE_REPORT or
    /// SIMULATED only), speed, current sign state and current are looked at. A sample published again with the same
    /// time is counted once.
    public func note(_ key: String?, _ numeric: Double?, cmd: Int, time: Int64) {
        guard let key, let v = numeric, v.isFinite else { return }
        lock.lock(); defer { lock.unlock() }
        switch key {
        case "driving_mode":
            guard cmd == Self.MODE_REPORT || cmd == Self.SIMULATED, v >= 0, v <= 255, v == v.rounded() else { return }
            let code = Int64(v)
            if modes[code] == nil {
                if modes.count >= Self.MAX_MODES { modesLeftOut += 1; mode = nil; return }
                modes[code] = Mode(); order.append(code)
            }
            modes[code]!.reports += 1; mode = code
        case "speed_kmh":
            guard let m = mode, modes[m] != nil, v >= 0, v <= 200 else { return }
            modes[m]!.speedReadings += 1
            if v > modes[m]!.topKmh { modes[m]!.topKmh = v }
        case "current_sign_state":
            sign.signState(v); if time != signStateTime { signStates += 1; signStateTime = time }
        case "current_a":
            sign.current(v); if time != currentTime { currents += 1; currentTime = time }
        default: break
        }
    }

    /// A new connection, scooter or simulation: nothing seen yet.
    public func clear() {
        lock.lock(); defer { lock.unlock() }
        order.removeAll(); modes.removeAll(); mode = nil; modesLeftOut = 0; sign = PowerSign(); signStates = 0; currents = 0
        currentTime = Int64.min; signStateTime = Int64.min
    }

    /// drive_modes: one row per code in the order first seen; the current one marked.
    public func driveModes() -> DiagnosticsMap {
        lock.lock(); defer { lock.unlock() }
        var out = DiagnosticsMap()
        out.put("modes", .list(order.map { code in
            let m = modes[code]!
            var r = DiagnosticsMap()
            r.put("code", .long(code))
            r.put("reports", .long(m.reports))
            r.put("speed_readings", .long(m.speedReadings))
            r.put("top_speed_kmh", m.topKmh < 0 ? .null : .string(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), m.topKmh)))
            r.put("current", .bool(code == mode))
            return .map(r)
        }))
        if modesLeftOut > 0 { out.put("codes_left_out", .long(modesLeftOut)) }
        return out
    }

    /// power_sign: whether the scooter's current has a known direction now and for a recording, the basis for it, and
    /// the raw facts behind it.
    public func powerSign() -> DiagnosticsMap {
        lock.lock(); defer { lock.unlock() }
        let seen = currents > 0 || signStates > 0
        var out = DiagnosticsMap()
        out.put("current_direction_known", seen ? .bool(sign.signedNow) : .null)
        out.put("basis", .string(!seen ? "no_readings" : Self.basis(sign)))
        out.put("recording_direction_known", seen ? .bool(sign.signedRide) : .null)
        out.put("sign_state_reports", .long(signStates))
        out.put("sign_state_ever_0_or_1", .bool(sign.everKnown))
        out.put("latest_sign_state_unknown", .bool(sign.latestUnknown))
        out.put("current_readings", .long(currents))
        out.put("negative_current_before_sign_state", .bool(sign.sawNegative))
        return out
    }

    /// Which PowerSign rule decided signedNow.
    static func basis(_ s: PowerSign) -> String {
        if s.everKnown && !s.latestUnknown { return "sign_state" }
        if s.everKnown { return "sign_state_lost" }
        if !s.present { return "no_sign_state" }
        return s.sawNegative ? "negative_current" : "unsigned"
    }
}
