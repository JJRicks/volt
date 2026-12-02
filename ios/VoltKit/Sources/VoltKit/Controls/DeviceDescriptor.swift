// What Volt knows about one scooter's identity, with provenance. Ported from Volt's DeviceDescriptor.java.
// Parity: ios/Parity/controls-v1.json ("descriptors", "resolve").
//
// The serial-derived model ID (serial characters 1-4) is Volt's own adapter; the official app never derives a model
// from the serial, so its group rules test only the advertised model ID. Holds no serial, address or name: the region
// and the serial's model ID are derived once.

public struct DeviceDescriptor: Equatable, Sendable, CustomStringConvertible {
    public enum PidSource: String, Sendable { case advertised = "ADVERTISED", serial = "SERIAL", none = "NONE" }

    /// The official app 2.1.9's region enum; an unknown two-letter code maps to "NA" (never nil), an invalid serial to nil.
    public static let oemAreas = ["NA", "CN", "UK", "ID", "IN", "IT", "NL", "NZ", "SG", "ES", "TH", "SE", "JP", "EU", "US", "CA",
                                  "KR", "FR", "DE", "AT", "AU", "RU", "NE", "PL", "WE", "ME", "DK"]

    /// Firmware strings from 0x73 (meter, controller, BMS, screen, UWB). nil = group absent or not printable.
    public struct Firmware: Equatable, Sendable {
        public static let none = Firmware(meter: nil, controller: nil, bms: nil, screen: nil, uwb: nil, observedMs: -1)
        public let meter, controller, bms, screen, uwb: String?
        public let observedMs: Int64

        public init(meter: String?, controller: String?, bms: String?, screen: String?, uwb: String?, observedMs: Int64) {
            self.meter = Firmware.clean(meter); self.controller = Firmware.clean(controller); self.bms = Firmware.clean(bms)
            self.screen = Firmware.clean(screen); self.uwb = Firmware.clean(uwb); self.observedMs = observedMs
        }

        public var any: Bool { meter != nil || controller != nil || bms != nil || screen != nil || uwb != nil }

        /// At most 16 printable ASCII characters, else nil. Telemetry marks undecodable groups "… (raw)".
        static func clean(_ value: String?) -> String? {
            guard let value, !value.isEmpty, value.utf16.count <= 16, !value.hasSuffix("(raw)") else { return nil }
            for c in value.utf16 where c < 33 || c > 126 { return nil }
            return value
        }
    }

    /// "" or the canonical decimal 0-65535 as the advertisement renders it.
    public let advertisedPid: String
    /// 0 when not captured.
    public let advertisedWallMs: Int64
    /// "" or the four ASCII digits at serial[1..<5].
    public let serialPid: String
    /// nil when the serial fails [A-Za-z][A-Za-z0-9]{16}; else serial[8..<10] as written (the official match is case-sensitive).
    public let region: String?
    public let firmware: Firmware
    public let firmwareThisSession: Bool
    public let transport: TransportKind
    /// 0 owner, 1 shared user.
    public let role: Int
    public let simulated: Bool
    /// The owner's own answer to "Which scooter is this?" ("" when none): name and photo only, never evidence for a rule.
    public let ownerModel: String

    private init(advertisedPid: String?, advertisedWallMs: Int64, serialPid: String, region: String?, firmware: Firmware?,
                 firmwareThisSession: Bool, transport: TransportKind?, role: Int, simulated: Bool, ownerModel: String? = "") {
        self.advertisedPid = DeviceIdentity.canonicalPid(advertisedPid)
        self.advertisedWallMs = self.advertisedPid.isEmpty ? 0 : max(0, advertisedWallMs)
        self.serialPid = serialPid
        self.region = region
        self.firmware = firmware ?? .none
        self.firmwareThisSession = firmwareThisSession && self.firmware.any
        self.transport = transport ?? .unverified
        self.role = role
        self.simulated = simulated
        if let ownerModel, ownerModel.utf16.count <= ScooterModels.maxTyped { self.ownerModel = ownerModel } else { self.ownerModel = "" }
    }

    /// Never fails: malformed input becomes "absent".
    public static func of(serial: String?, advertisedPid: String?, advertisedWallMs: Int64 = 0, firmware: Firmware? = nil,
                          firmwareThisSession: Bool = false, transport: TransportKind? = .standard, role: Int = 0) -> DeviceDescriptor {
        let s = Array((serial ?? "").utf16)
        var digits = ""
        if s.count >= 5 {
            let part = s[1..<5]
            if part.allSatisfy({ $0 >= 48 && $0 <= 57 }) { digits = String(decoding: part, as: UTF16.self) }
        }
        let region = validSerial(serial ?? "") ? String(decoding: s[8..<10], as: UTF16.self) : nil
        return DeviceDescriptor(advertisedPid: advertisedPid, advertisedWallMs: advertisedWallMs, serialPid: digits, region: region,
                                firmware: firmware, firmwareThisSession: firmwareThisSession, transport: transport, role: role,
                                simulated: false)
    }

    /// The developer simulator's descriptor; "" (or nil) stands in for the default UT5 MAX simulator (serial-like 2538).
    /// An invalid ID (not 0-65535) simulates an unidentified model, never the UT5 MAX. The region is a synthetic serial
    /// region (two capital letters, else none).
    public static func simulated(_ advertisedPid: String?, role: Int = 0, region: String? = nil) -> DeviceDescriptor {
        let pid = DeviceIdentity.canonicalPid(advertisedPid)
        let ut5 = advertisedPid == nil || advertisedPid!.isEmpty
        var area: String?
        if let region, region.utf16.count == 2, region.utf16.allSatisfy({ $0 >= 65 && $0 <= 90 }) { area = region }
        return DeviceDescriptor(advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1, serialPid: ut5 ? "2538" : "", region: area,
                                firmware: Firmware.none, firmwareThisSession: false, transport: .standard, role: role, simulated: true)
    }

    public func withFirmware(_ fw: Firmware?, thisSession: Bool) -> DeviceDescriptor {
        DeviceDescriptor(advertisedPid: advertisedPid, advertisedWallMs: advertisedWallMs, serialPid: serialPid, region: region, firmware: fw,
                         firmwareThisSession: thisSession, transport: transport, role: role, simulated: simulated, ownerModel: ownerModel)
    }
    public func withAdvertised(_ pid: String?, wallMs: Int64) -> DeviceDescriptor {
        DeviceDescriptor(advertisedPid: pid, advertisedWallMs: wallMs, serialPid: serialPid, region: region, firmware: firmware,
                         firmwareThisSession: firmwareThisSession, transport: transport, role: role, simulated: simulated, ownerModel: ownerModel)
    }
    public func withOwnerModel(_ model: String?) -> DeviceDescriptor {
        DeviceDescriptor(advertisedPid: advertisedPid, advertisedWallMs: advertisedWallMs, serialPid: serialPid, region: region, firmware: firmware,
                         firmwareThisSession: firmwareThisSession, transport: transport, role: role, simulated: simulated, ownerModel: model)
    }

    /// The model ID the official rules may test: the advertised one, or "" when none.
    public var rulePid: String { advertisedPid }
    public var pidSource: PidSource { !advertisedPid.isEmpty ? .advertised : !serialPid.isEmpty ? .serial : .none }
    /// The first four digits of the advertised model ID, else the serial's, else "".
    public var family: String { !advertisedPid.isEmpty ? String(advertisedPid.prefix(4)) : serialPid }
    public var conflict: Bool { !advertisedPid.isEmpty && !serialPid.isEmpty && !advertisedPid.hasPrefix(serialPid) }
    public var fullPid: Bool { advertisedPid.utf8.count == 5 }
    public var variantDigit: Int { fullPid ? Int(Array(advertisedPid.utf8)[4]) - 48 : -1 }
    public var oemArea: String? {
        guard let region else { return nil }
        return DeviceDescriptor.oemAreas.contains(region) ? region : "NA"
    }
    /// The official SKU bucket: ITA (IT, DE, NE), USA (US, CN, RU), EUR for everything else, no region included.
    public var sku: String {
        let a = oemArea
        if a == "IT" || a == "DE" || a == "NE" { return "ITA" }
        if a == "US" || a == "CN" || a == "RU" { return "USA" }
        return "EUR"
    }

    /// The identity fields phase 0's ModelRegistry.resolve reads.
    public var identity: DeviceIdentity { DeviceIdentity(advertisedPid: advertisedPid, serialPid: serialPid, transport: transport) }

    public static func validSerial(_ s: String) -> Bool { DeviceIdentity.validSerial(s) }

    /// The official app's lexicographic String.compareTo (UTF-16 units), so "2.0.10.0" sorts before "2.0.2.0".
    public static func compareOem(_ a: String, _ b: String) -> Int {
        let x = Array(a.utf16), y = Array(b.utf16)
        for i in 0..<min(x.count, y.count) where x[i] != y[i] { return Int(x[i]) - Int(y[i]) }
        return x.count - y.count
    }

    /// Profile fields this descriptor contributes (advertised model ID and its capture time). The region is never stored.
    public var storedFields: [(String, String)] { [("pid_advertised", advertisedPid), ("pid_advertised_wall", String(advertisedWallMs))] }

    public var description: String {
        "DeviceDescriptor{pid=\(advertisedPid.isEmpty ? "-" : advertisedPid),serialPid=\(serialPid.isEmpty ? "-" : serialPid),region=\(region ?? "null")"
            + ",meter=\(firmware.meter ?? "null")\(firmwareThisSession ? "" : "(stored)"),transport=\(transport.rawValue),role=\(role)"
            + "\(simulated ? ",simulated" : "")\(ownerModel.isEmpty ? "" : ",owner says " + ownerModel)}"
    }
}

extension DeviceIdentity {
    init(advertisedPid: String, serialPid: String, transport: TransportKind) {
        self.advertisedPid = advertisedPid
        self.serialPid = serialPid
        self.transport = transport
    }
}

public extension ModelRegistry {
    /// Java's resolve(DeviceDescriptor): nil is the shared layer.
    static func resolve(_ d: DeviceDescriptor?) -> Resolution {
        guard let d else { return Resolution(layer: .shared, matchedPrefix: "", conflict: false) }
        return resolve(d.identity)
    }
}
