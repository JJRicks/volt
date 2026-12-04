// Diagnostics' Export (ScooterService.snapshot, "navee-diagnostics.json"): the connection's state, every reading with its
// age and source read, and the raw read payloads, never a sensitive command's (credentials, owner check, PIN) and never
// a key. The same fields as Android's file, in Android's names; what the iPhone doesn't keep is written empty or null.
import Foundation

public struct StatsDiagnosticsExport {
    public struct Field: Equatable, Sendable {
        public let group: String, key: String, label: String
        public let value: String?
        public let number: Double?
        public let ageMs: Int64?
        public let sourceCmd: Int
        public init(group: String, key: String, label: String, value: String?, number: Double?, ageMs: Int64?, sourceCmd: Int) {
            self.group = group; self.key = key; self.label = label; self.value = value; self.number = number; self.ageMs = ageMs; self.sourceCmd = sourceCmd
        }
    }

    public var appVersion: String
    public var capturedAtMs: Int64
    public var simulated: Bool
    public var connected: Bool
    /// BleController.State's name: DISCONNECTED, SCANNING, CONNECTING, AUTHENTICATING, READY or WAITING.
    public var connection: String
    public var fields: [Field]
    public var frames: [StatsDiagnostics.Frame]

    public init(appVersion: String, capturedAtMs: Int64, simulated: Bool, connected: Bool, connection: String,
                fields: [Field], frames: [StatsDiagnostics.Frame]) {
        self.appVersion = appVersion; self.capturedAtMs = capturedAtMs; self.simulated = simulated; self.connected = connected
        self.connection = connection; self.fields = fields; self.frames = frames
    }

    /// Telemetry's metrics as the file's fields: age from the session clock (null for one never read). `restored`:
    /// the readings are kept from an earlier session (no session has opened), read at no time of this one; Android's
    /// export never holds them (its telemetry is the session's), so each has no age (#743 r2 F10).
    public static func fields(_ metrics: [Metric], nowMs: Int64, restored: Bool = false) -> [Field] {
        metrics.map { m in
            Field(group: m.group, key: m.key, label: m.label, value: m.value, number: m.numericValue,
                  ageMs: restored || m.updatedMs < 0 ? nil : nowMs - m.updatedMs, sourceCmd: m.sourceCmd)
        }
    }

    /// The file's text: two-space indented JSON, keys in Android's order of writing.
    public func json() -> String {
        var out = "{\n"
        var first = true
        func line(_ key: String, _ value: String) {
            out += (first ? "" : ",\n") + "  " + HistoryJSON.quote(key) + ": " + value
            first = false
        }
        func text(_ s: String?) -> String { s.map { HistoryJSON.quote($0) } ?? "null" }
        line("format", text("navee-offline-diagnostics-v1"))
        line("app_version", text(appVersion))
        line("captured_at_ms", String(capturedAtMs))
        line("simulated", simulated ? "true" : "false")
        line("connected", connected ? "true" : "false")
        line("connection", text(connection))
        line("mtu", "null")
        line("connection_events_loaded", "false")
        line("connection_events_storage_healthy", "false")
        line("connection_events", "[]")
        var items: [String] = []
        for f in fields {
            var parts: [String] = []
            parts.append("\"group\": " + text(f.group))
            parts.append("\"key\": " + text(f.key))
            parts.append("\"label\": " + text(f.label))
            parts.append("\"value\": " + text(f.value))
            parts.append("\"number\": " + (f.number.map { HistoryJSON.number($0) } ?? "null"))
            parts.append("\"age_ms\": " + (f.ageMs.map { String($0) } ?? "null"))
            parts.append("\"source\": " + (f.sourceCmd < 0 ? "null" : text(StatsDiagnostics.hex2(f.sourceCmd))))
            items.append("    {\n      " + parts.joined(separator: ",\n      ") + "\n    }")
        }
        line("fields", items.isEmpty ? "[]" : "[\n" + items.joined(separator: ",\n") + "\n  ]")
        var raw: [String] = []
        for f in frames where !ScooterCommands.sensitiveCommand(f.cmd) {
            raw.append("    " + text(StatsDiagnostics.hex2(f.cmd)) + ": " + text(StatsDiagnostics.hex(f.bytes)))
        }
        line("raw_diagnostic_payloads", raw.isEmpty ? "{}" : "{\n" + raw.joined(separator: ",\n") + "\n  }")
        line("control_results", "{}")
        return out + "\n}"
    }
}
