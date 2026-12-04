// Data's Diagnostics tab (StatsScreen's diagnostics section and refreshDiagnostics, BleController.event): the raw read
// payloads as Android lists them (never a sensitive command's: credentials, the owner check, PIN), the recent connection
// events (newest first, at most 12 shown of the 180 kept, each with its own time), and the Refresh button's wait for
// the diagnostic reads (up to 8 s).
import Foundation

public enum StatsDiagnostics {
    /// StatsScreen.REFRESH_TIMEOUT_MS.
    public static let refreshTimeoutMs: Int64 = 8_000
    /// StatsScreen.refreshEvents: the newest 12 events.
    public static let shownEvents = 12

    /// One read's last payload (status byte first), as Telemetry.frames keeps it.
    public struct Frame: Equatable, Sendable {
        public let cmd: Int
        public let status: Int?
        public let bytes: [UInt8]
        public init(cmd: Int, status: Int?, bytes: [UInt8]) { self.cmd = cmd; self.status = status; self.bytes = bytes }
    }

    /// StatsScreen.refresh's raw block: "0x70  status 0  12 bytes" then the payload's hex, frames apart by a blank line;
    /// a sensitive command's frame is never shown. nil: none yet.
    public static func payloads(_ frames: [Frame]) -> String? {
        var parts: [String] = []
        for f in frames where !ScooterCommands.sensitiveCommand(f.cmd) {
            let status = f.status.map { String($0) } ?? "null"
            parts.append(hex2(f.cmd) + "  status " + status + "  " + String(f.bytes.count) + " bytes\n" + hex(f.bytes))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// String.format("0x%02X").
    static func hex2(_ cmd: Int) -> String {
        let digits = String(cmd & 0xff, radix: 16, uppercase: true)
        return "0x" + (digits.count < 2 ? "0" : "") + digits
    }

    /// Protocol.hex: lower-case pairs, no spaces.
    public static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var out = ""
        for b in bytes { out.append(digits[Int(b >> 4)]); out.append(digits[Int(b & 15)]) }
        return out
    }

    /// StatsScreen.refreshEvents: "HH:mm:ss  text" split into its time and its words, newest first.
    public static func shown(_ events: [String]) -> [(time: String, text: String)] {
        let start = Swift.max(0, events.count - shownEvents)
        var out: [(time: String, text: String)] = []
        for line in events[start...].reversed() {
            if let split = line.range(of: "  "), split.lowerBound > line.startIndex {
                out.append((String(line[..<split.lowerBound]), String(line[split.lowerBound...]).trimmingCharacters(in: .whitespaces)))
            } else {
                out.append(("", line))
            }
        }
        return out
    }

    /// StatsScreen.refreshInFlight: the Refresh waits until every diagnostic read has answered since it was asked
    /// (each read's response_xx reading updated at or after `requestedMs`), or for 8 s.
    public static func refreshing(requestedMs: Int64?, nowMs: Int64, answeredMs: [String: Int64]) -> Bool {
        guard let requestedMs else { return false }
        if nowMs - requestedMs > refreshTimeoutMs { return false }
        for cmd in ScooterCommands.diagnosticReads() {
            let key = "response_" + String(format: "%02x", cmd)
            guard let at = answeredMs[key], at >= requestedMs else { return true }
        }
        return false
    }
}

/// BleController's event list: each line "HH:mm:ss  text" in the phone's clock, the last 180 kept, memory only. A line
/// that would name a PIN is never kept (Android never logs one). Lines about the owner key ("Checking the owner key")
/// are kept: an event's words never carry the key itself.
public struct DiagnosticsEventLog: Equatable, Sendable {
    public static let kept = 180
    public private(set) var lines: [String] = []
    public init() {}

    public mutating func add(_ text: String, wallMs: Int64, zone: TimeZone = .current) {
        let lower = text.lowercased()
        if lower.contains("\"pin\"") || lower.contains(" pin ") || lower.hasSuffix(" pin") { return }
        lines.append(DiagnosticsEventLog.clock(wallMs, zone) + "  " + text)
        if lines.count > DiagnosticsEventLog.kept { lines.removeFirst(lines.count - DiagnosticsEventLog.kept) }
    }

    /// One line as the log keeps it ("HH:mm:ss  text"), for logs kept elsewhere (the Couldn't connect report's journal).
    public static func line(_ text: String, wallMs: Int64, zone: TimeZone = .current) -> String { clock(wallMs, zone) + "  " + text }

    /// SimpleDateFormat("HH:mm:ss", Locale.ROOT).
    static func clock(_ wallMs: Int64, _ zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = Date(timeIntervalSince1970: Double(wallMs) / 1000)
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        func two(_ n: Int?) -> String { let v = n ?? 0; return (v < 10 ? "0" : "") + String(v) }
        return two(c.hour) + ":" + two(c.minute) + ":" + two(c.second)
    }
}
