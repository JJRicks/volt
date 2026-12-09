// ConnectionReport.java: connection details for a scooter that never connected: what happened at each step, and nothing
// about who or where. Decisions and text only; the app offers it (lane P8: after two failed first connections) and
// opens the email.
import Foundation

public enum ConnectionReport {
    /// Settings key prefix, one answer per scooter profile: "never", "sent" or "later:<wall ms>".
    public static let PREFIX = "connect_report_"
    /// Failed attempts before Volt offers to send the details; one failure is often just range or power.
    public static let ATTEMPTS = 2
    public static let MAX_EVENTS = 40, MAX_ACTIVITY = 60

    /// This app session's connection attempts for one scooter. The saved connection log has no scooter identity, so the
    /// offer counts, and the email shares, only the scooter attempted last.
    public final class Journal: @unchecked Sendable {
        private let lock = NSLock()
        private var profile = ""
        private var records: [ConnectionEventLog.Record] = []
        private var activity: [String] = []
        private var mtu: Int?
        public init() {}
        /// Another scooter's attempt starts a fresh journal; the same scooter keeps adding.
        public func attempt(_ profileId: String?) {
            lock.lock(); defer { lock.unlock() }
            guard let profileId, profileId != profile else { return }
            profile = profileId; records.removeAll(); activity.removeAll(); mtu = nil
        }
        /// The negotiated MTU of the last link that came up for this scooter (the iPhone's report: Android reads its
        /// controller's), kept across connections in this app session.
        public func linkMtu(_ profileId: String?, _ value: Int) {
            lock.lock(); defer { lock.unlock() }
            guard profile == profileId else { return }
            mtu = value
        }
        public func linkMtu(_ profileId: String?) -> Int? {
            lock.lock(); defer { lock.unlock() }
            return profile == profileId ? mtu : nil
        }
        public func record(_ profileId: String?, _ r: ConnectionEventLog.Record) {
            lock.lock(); defer { lock.unlock() }
            guard profile == profileId else { return }
            records.append(r); if records.count > ConnectionReport.MAX_EVENTS { records.removeFirst() }
        }
        public func line(_ profileId: String?, _ text: String) {
            lock.lock(); defer { lock.unlock() }
            guard profile == profileId else { return }
            activity.append(text); if activity.count > ConnectionReport.MAX_ACTIVITY * 3 { activity.removeFirst() }
        }
        public func records(_ profileId: String?) -> [ConnectionEventLog.Record] {
            lock.lock(); defer { lock.unlock() }
            return profile == profileId ? records : []
        }
        public func activity(_ profileId: String?) -> [String] {
            lock.lock(); defer { lock.unlock() }
            return profile == profileId ? activity : []
        }
    }

    /// A step the scooter should have passed and did not; ordinary pauses and the owner's own actions never count.
    public static func failure(_ reason: ConnectionEventLog.Reason) -> Bool {
        switch reason {
        case .CONNECT_TIMEOUT, .CONNECT_FAILED, .NATIVE_DISCONNECT, .SERVICE_DISCOVERY_FAILED, .NOTIFICATION_FAILED,
             .AUTHENTICATION_FAILED, .UNSUPPORTED_RESPONSE, .WRITE_FAILED, .WRITE_TIMEOUT: return true
        default: return false
        }
    }

    /// Failed attempts since the last successful connection, newest first, stopping at that success.
    public static func failedAttempts(_ records: [ConnectionEventLog.Record]) -> Int {
        var failed = 0
        for r in records.reversed() {
            if r.reason == .AUTHENTICATED_READY { break }
            if failure(r.reason) { failed += 1 }
        }
        return failed
    }

    /// Offer once enough attempts have failed on a scooter that has never connected, unless the owner answered.
    public static func due(neverConnected: Bool, _ records: [ConnectionEventLog.Record], stored: String?, nowMs: Int64) -> Bool {
        neverConnected && failedAttempts(records) >= ATTEMPTS && ReportInvite.due(stored, nowMs: nowMs)
    }

    // Connection activity is shared only when it is a protocol step or a fixed notice: a notice can name a saved scooter.
    static let SAFE = "\\d\\d:\\d\\d:\\d\\d  (?:"
        + "(?:Send|Receive) 0x[0-9A-F]{2}(?: · status \\d+)? · \\d+ bytes|Send 0x[0-9A-F]{2} \\(\\d+ bytes\\)"
        + "|Bluetooth MTU \\d+|Reconnect in \\d+s|Owner authenticated locally|Model ID captured"
        + "|Ignored a scooter reply that failed its checks|Scooter replies use the header-free checksum"
        + "|(?:Timed out|Connection lost|Signal lost|Connection failed|Send failed|Owner check failed|Owner identity rejected"
        + "|Unsupported scooter|Unsupported firmware|Unrecognised scooter|Not the saved scooter|Bluetooth off"
        + "|Scooter may have restarted Bluetooth)"
        + "(?: · retrying| · change cancelled| · change not confirmed| · reconnecting to confirm)?(?: \\(-?\\d+\\))?)"
    /// BleController's activity line for the link's MTU (onMtuChanged's event), a protocol step SAFE shares.
    public static func mtuLine(_ mtu: Int) -> String { "Bluetooth MTU " + String(mtu) }

    public static func safe(_ line: String?) -> Bool { line.map { JavaRegex.matches($0, SAFE) } ?? false }

    /// The report: app, phone, the scooter's advertised Model ID if any, then the connection events (times relative to the
    /// first one) and the safe activity lines, in order and without times of day. Android's "android_sdk": the iPhone
    /// writes "ios_version".
    public static func json(appVersion: String, iosVersion: String, phone: String, modelId: String?, transport: String, mtu: Int,
                            records: [ConnectionEventLog.Record], activity: [String]) -> String {
        json(appVersion: appVersion, iosVersion: iosVersion, phone: phone, modelId: modelId, transport: transport, mtu: mtu,
             records: records, activity: activity, keyRoute: nil, setup: nil)
    }

    /// The same, with how the scooter was set up (approved Dec 7; 2.0.8, #994): `keyRoute` its key's route as diagnostics
    /// report it (KeyRoute.reported; nil leaves the section out), the route group the owner reads (made, typed, account,
    /// file, captured or unknown), and setup's record for it (`setup`, SetupWays.report: the way setup was on, the rider's
    /// "keep using the NAVEE app" answer, and the refusal line Connect showed). Fixed words only: never the key, the
    /// account number or a name.
    public static func json(appVersion: String, iosVersion: String, phone: String, modelId: String?, transport: String, mtu: Int,
                            records: [ConnectionEventLog.Record], activity: [String], keyRoute: String?,
                            setup: DiagnosticsMap?) -> String {
        var tree = DiagnosticsMap()
        tree.put("format", .string("volt-connection-report-v1"))
        tree.put("app_version", .string(appVersion))
        var phoneInfo = DiagnosticsMap()
        phoneInfo.put("ios_version", .string(iosVersion)); phoneInfo.put("model", .string(phone))
        tree.put("phone", .map(phoneInfo))
        var scooter = DiagnosticsMap()
        scooter.put("pid", .string((modelId ?? "").isEmpty ? "unknown" : modelId!))
        scooter.put("transport", .string(transport)); scooter.put("mtu", .long(Int64(mtu)))
        tree.put("scooter", .map(scooter))
        if let keyRoute {
            var section = DiagnosticsMap()
            let route = KeyRoute.known(keyRoute)
            section.put("key_route", .string(route))
            section.put("route", .string(routeGroup(route)))
            let record = setup ?? SetupWays.report(way: nil, keepsNavee: nil, shown: nil)
            for key in record.keys { section.put(key, record[key] ?? .null) }
            tree.put("setup", .map(section))
        }
        let from = max(0, records.count - MAX_EVENTS)
        let start = records.isEmpty ? 0 : records[from].elapsedMs
        tree.put("connection_events", .list(records[from...].map { r in
            var e = DiagnosticsMap()
            e.put("at_ms", .long(r.elapsedMs - start)); e.put("reason", .string(r.reason.rawValue)); e.put("phase", .string(r.phase.rawValue))
            if r.statusCode >= 0 { e.put("status_code", .long(Int64(r.statusCode))) }
            e.put("ui_visible", .bool(r.visible))
            return .map(e)
        }))
        // Shared in order without their time of day.
        let lines = activity.filter(safe).map { DiagnosticsValue.string(String($0.dropFirst(10))) }
        tree.put("activity", .list(Array(lines.suffix(MAX_ACTIVITY))))
        return DiagnosticsJSON.json(tree)
    }

    /// The owner's groups (Dec 7): made, typed, account (typed as a number), file, captured, or unknown.
    public static func routeGroup(_ route: String?) -> String {
        switch KeyRoute.known(route) {
        case KeyRoute.MADE: return "made"
        case KeyRoute.TYPED: return "typed"
        case KeyRoute.ACCOUNT_ID: return "account"
        case KeyRoute.HELPER_FILE, KeyRoute.SETUP_FILE: return "file"
        case KeyRoute.SHIZUKU, KeyRoute.CHROME_USB, KeyRoute.DESKTOP_HELPER: return "captured"
        default: return "unknown"
        }
    }

    public static func subject(_ modelId: String?) -> String {
        "Volt connection details · " + ((modelId ?? "").isEmpty ? "model not identified" : "Model " + modelId!)
    }

    /// The whole email: the model prompt, a short note, then the report. (The owner's own model answer joins it with
    /// Help support your model.)
    public static func body(_ json: String) -> String {
        ReportInvite.NAME_PROMPT + "\n\nVolt could not connect to this scooter. These are its connection details; it is everything Volt sends, and nothing is attached.\n\n" + json
    }
}
