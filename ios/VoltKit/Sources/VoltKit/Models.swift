// Which scooter this is, and what Volt lets it do. Ported from Volt's AdvertisedIdentity.java, DeviceDescriptor.java
// (the identity fields) and ModelRegistry.resolve (the layer). Parity: ios/Parity/models-v1.json.
//
// Controls are gated per model from the start. Phase 0 ports no setting at all: every model gets readings, and lock
// is the only control the gate can name. A model Volt hasn't identified gets readings and lock only, never another
// model's controls; when settings are ported they come from ModelRegistry's per-model rules, with no fallback to the
// UT5 MAX's list (ios/README.md).
import Foundation

public enum TransportKind: String, Sendable {
    case standard = "STANDARD", ldEbike = "LD_EBIKE", digitechEbike = "DIGITECH_EBIKE", exo = "EXO", unverified = "UNVERIFIED"
}

public enum AdvertisedIdentity {
    public struct Result: Equatable, Sendable {
        public let pid: String
        public let marker: Int
        public let transport: TransportKind
    }

    /// The Model ID from an advertisement's manufacturer data (CBAdvertisementDataManufacturerDataKey: the type-0xFF
    /// AD structure's bytes), read as the official app reads it: PID = mfr[1] | mfr[2] << 8, unpadded decimal; the
    /// marker is mfr[0]. iOS never hands an app the raw scan record, so Android's fallback (record bytes 6..7) has no
    /// counterpart here. Only the model ID leaves this parser.
    public static func parse(manufacturerData m: [UInt8]) -> Result? {
        guard m.count > 2 else { return nil }
        let marker = Int(m[0]), pid = Int(m[1]) | Int(m[2]) << 8
        let transport: TransportKind = pid == 27361 ? .ldEbike : pid == 27391 ? .digitechEbike
            : pid == 27681 && marker == 5 ? .exo : .standard
        return Result(pid: String(pid), marker: marker, transport: transport)
    }

    /// The scooter's Bluetooth hardware address as its advertisement carries it: manufacturer data bytes 3-8, after
    /// the marker and the model ID, in the order they arrive (byte order not yet confirmed on hardware). CoreBluetooth
    /// exposes no MAC through CBPeripheral, but this lets a saved scooter be matched before connecting, as Android's
    /// hardwareMatch does by MAC. Volt's Java parser deliberately never returns these bytes; keep them out of logs.
    public static func hardwareAddress(manufacturerData m: [UInt8]) -> [UInt8]? {
        m.count >= 9 ? Array(m[3..<9]) : nil
    }
}

public enum ScooterAdvertisement {
    /// Whether a scan result is worth reporting as a scooter: a name containing "navee" (any case), the scooter's
    /// service in the advertisement, or manufacturer data carrying a model ID the official app lists and an address
    /// (so --mac still finds a scooter renamed without the word).
    /// A packet the scan reports: a saved scooter's (by its peripheral or address: `known`) whatever it carries, as
    /// BleController.scan lets a known MAC through, else one isScooter recognises.
    public static func reported(name: String, advertisesService: Bool, manufacturerData: [UInt8]?, known: Bool) -> Bool {
        known || isScooter(name: name, advertisesService: advertisesService, manufacturerData: manufacturerData)
    }

    public static func isScooter(name: String, advertisesService: Bool, manufacturerData: [UInt8]?) -> Bool {
        if advertisesService || name.lowercased().contains("navee") { return true }
        guard let m = manufacturerData, AdvertisedIdentity.hardwareAddress(manufacturerData: m) != nil,
              let pid = AdvertisedIdentity.parse(manufacturerData: m)?.pid else { return false }
        return ModelRegistry.isListed(pid)
    }
}

/// The identity fields ModelRegistry.resolve reads (DeviceDescriptor.of).
public struct DeviceIdentity: Equatable, Sendable {
    public let advertisedPid: String
    public let serialPid: String
    public let transport: TransportKind

    public init(serial: String?, advertisedPid: String?, transport: TransportKind = .standard) {
        let s = serial ?? ""
        var digits = ""
        if s.count >= 5 {
            let part = Array(s.unicodeScalars)[1..<5]
            if part.allSatisfy({ $0 >= "0" && $0 <= "9" }) { digits = String(String.UnicodeScalarView(part)) }
        }
        self.serialPid = digits
        self.advertisedPid = DeviceIdentity.canonicalPid(advertisedPid)
        self.transport = transport
    }

    /// Whether anything identifies the model yet (an advertised or serial model ID).
    public var identified: Bool { !advertisedPid.isEmpty || !serialPid.isEmpty }
    var family: String { !advertisedPid.isEmpty ? String(advertisedPid.prefix(4)) : serialPid }
    var conflict: Bool { !advertisedPid.isEmpty && !serialPid.isEmpty && !advertisedPid.hasPrefix(serialPid) }

    /// The 17-character serial Volt accepts: a letter, then letters or digits.
    public static func validSerial(_ s: String) -> Bool {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count == 17 else { return false }
        for (i, c) in scalars.enumerated() {
            let letter = (c >= "A" && c <= "Z") || (c >= "a" && c <= "z")
            if !(letter || (i > 0 && c >= "0" && c <= "9")) { return false }
        }
        return true
    }

    static func canonicalPid(_ value: String?) -> String {
        guard let value, !value.isEmpty, value.count <= 5, value.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let n = Int(value), n <= 65535, String(n) == value else { return "" }
        return value
    }
}

public enum ModelLayer: String, Sendable {
    case ut5Max = "UT5_MAX", oemGroup = "OEM_GROUP", shared = "SHARED"
    case unsupportedProduct = "UNSUPPORTED_PRODUCT", unsupportedTransport = "UNSUPPORTED_TRANSPORT"
}

public enum ModelRegistry {
    public struct Resolution: Equatable, Sendable {
        public let layer: ModelLayer
        public let matchedPrefix: String
        public let conflict: Bool
    }

    static let golf = ["2435", "2515", "2696", "2697", "2700", "2777", "2778", "2779", "2780"]
    static let otherTransport = ["27361", "27391"]
    static let exo = ["27681"]
    /// Every model-ID literal in the official app 2.1.9's code (87).
    static let listed = ["2213", "2305", "2306", "2314", "2315", "2322", "2326", "2327", "2328", "2329", "2332", "2333", "2334",
        "2345", "2353", "2401", "2402", "2403", "2416", "2417", "2418", "2422", "2435", "2436", "2437", "2438", "2441", "2442",
        "2443", "2449", "2504", "2505", "2506", "2509", "2515", "2517", "2518", "2519", "2529", "2538", "2543", "2545", "2546",
        "2547", "2548", "2549", "2566", "2573", "2582", "2583", "2584", "2585", "2611", "2612", "2619", "2620", "2623", "2634",
        "2643", "2646", "2657", "2658", "2696", "2697", "2700", "2701", "2704", "2707", "2714", "2745", "2753", "2754", "2777",
        "2778", "2779", "2780", "2781", "2782", "2799", "2800", "2808", "2809", "2810", "2811", "27361", "27391", "27681"]

    /// First match wins: a non-standard transport; an advertised LD/Digitech/Exo/golf ID; serial model 2538 (UT5 MAX,
    /// even when an advertisement disagrees); an identity conflict (shared); a 2538 family; an advertised ID the
    /// official app lists (OEM group); otherwise shared.
    public static func resolve(_ d: DeviceIdentity) -> Resolution {
        if let known = lastResolution.answer(d) { return known }
        let made = resolveAfresh(d)
        lastResolution.keep(d, made)
        return made
    }

    /// resolve depends on the identity alone and the lists above never change, so the last answer is kept: every
    /// control decision asks it again, many times per reading (Dec 3 2026: 9% of the app tests' main thread).
    private static let lastResolution = LastResolution()
    private final class LastResolution: @unchecked Sendable {
        private var last: (identity: DeviceIdentity, resolution: Resolution)?
        private let lock = NSLock()
        func answer(_ d: DeviceIdentity) -> Resolution? {
            lock.lock(); defer { lock.unlock() }
            guard let last, last.identity == d else { return nil }
            return last.resolution
        }
        func keep(_ d: DeviceIdentity, _ r: Resolution) { lock.lock(); defer { lock.unlock() }; last = (d, r) }
    }

    static func resolveAfresh(_ d: DeviceIdentity) -> Resolution {
        if d.transport == .exo { return Resolution(layer: .unsupportedProduct, matchedPrefix: "", conflict: false) }
        if d.transport != .standard { return Resolution(layer: .unsupportedTransport, matchedPrefix: "", conflict: false) }
        let pid = d.advertisedPid
        var match = longestPrefix(pid, otherTransport)
        if !match.isEmpty { return Resolution(layer: .unsupportedTransport, matchedPrefix: match, conflict: false) }
        match = longestPrefix(pid, exo)
        if !match.isEmpty { return Resolution(layer: .unsupportedProduct, matchedPrefix: match, conflict: false) }
        match = longestPrefix(pid, golf)
        if !match.isEmpty { return Resolution(layer: .unsupportedProduct, matchedPrefix: match, conflict: false) }
        if d.serialPid == "2538" { return Resolution(layer: .ut5Max, matchedPrefix: "2538", conflict: d.conflict) }
        if d.conflict { return Resolution(layer: .shared, matchedPrefix: "", conflict: true) }
        if d.family == "2538" { return Resolution(layer: .ut5Max, matchedPrefix: "2538", conflict: false) }
        if !pid.isEmpty, !longestPrefix(pid, listed).isEmpty {
            return Resolution(layer: .oemGroup, matchedPrefix: longestPrefix(pid, listed), conflict: false)
        }
        return Resolution(layer: .shared, matchedPrefix: "", conflict: false)
    }

    /// ModelRegistry.oemListed: a model ID the official app 2.1.9 names.
    public static func isListed(_ pid: String) -> Bool { !longestPrefix(pid, listed).isEmpty }

    static func longestPrefix(_ pid: String, _ prefixes: [String]) -> String {
        var best = ""
        if pid.isEmpty { return best }
        for p in prefixes where pid.hasPrefix(p) && p.count > best.count { best = p }
        return best
    }
}

/// The controls a model may show. Phase 0 can only name lock; every other control waits for its per-model rule.
public enum Control: String, CaseIterable, Sendable {
    case lock
}

public enum ControlGate {
    /// Readings for every model; lock for any standard-transport scooter (Volt's shared lock rule). An unsupported
    /// product or transport gets no control. Nothing here falls back to another model's controls.
    public static func controls(for identity: DeviceIdentity) -> Set<Control> {
        switch ModelRegistry.resolve(identity).layer {
        case .unsupportedProduct, .unsupportedTransport: return []
        case .ut5Max, .oemGroup, .shared: return [.lock]
        }
    }
}
