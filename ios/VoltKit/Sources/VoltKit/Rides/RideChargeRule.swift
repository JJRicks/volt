// Ports of RideChargeRule.java (a ride recording and a charge never overlap) and RideAutoEnds.java (the count of
// recordings that ended by themselves, kept with a fixed-size Bloom filter of the rides counted).
#if canImport(CommonCrypto)
import CommonCrypto
#endif
import Foundation

/// A ride ends at once when its scooter reports charging in a reading taken after the ride started, unless the rider
/// started it by hand while charging (exempt until the charge ends or the scooter rides off). Record rides automatically
/// waits while the scooter charges and for 30 s after, so an unplug and replug never starts a ride.
public final class RideChargeRule {
    public static let settleMs: Int64 = 30_000
    public static let waitKey = PrefsRegistry.App.rideChargeWait.name
    public static let saveEveryMs: Int64 = 5_000

    /// A ride's standing against the charge, kept in its journal by these names.
    public enum Exempt: String, Sendable, CaseIterable {
        case NO, YES, UNDECIDED
        public static func of(_ stored: String?) -> Exempt { stored.flatMap(Exempt.init(rawValue:)) ?? .NO }
    }

    private var chargingProfile = ""
    private var seenMs: Int64 = -1
    private var ride: String?
    private var rideStartMs: Int64 = 0
    private var standing = Exempt.NO
    private var stopTriedRide: String?

    public init() {}

    /// Every change and tick: live is the selected scooter's fresh charging reading (nil: not fresh).
    public func observe(profile: String?, live: Bool?, nowMs: Int64) {
        let p = profile ?? ""
        if p != chargingProfile { chargingProfile = p; seenMs = -1 }
        if live == true { seenMs = nowMs }
    }

    /// A ride started (or was recovered) now; returns the standing to keep in the journal.
    public func rideStarted(_ rideId: String?, startMs: Int64, byHand: Bool, live: Bool?) -> Exempt {
        ride = rideId; rideStartMs = startMs
        standing = !byHand ? .NO : live == nil ? .UNDECIDED : live! ? .YES : .NO
        return standing
    }

    /// A recovered ride, with its journal's standing.
    public func rideRecovered(_ rideId: String?, startMs: Int64, stored: Exempt?) {
        ride = rideId; rideStartMs = startMs; standing = stored ?? .NO
    }

    public func tracks(_ rideId: String?) -> Bool { rideId != nil && rideId == ride }
    public func exempt(_ rideId: String?) -> Exempt { rideId != nil && rideId == ride ? standing : .NO }

    /// Updates the ride's standing from a fresh reading and returns whether the ride ends now because the scooter charges.
    public func endsRide(_ rideId: String?, live: Bool?, readingMs: Int64, movingFast: Bool) -> Bool {
        guard let rideId, rideId == ride else { return false }
        if standing == .UNDECIDED && movingFast { standing = .NO }
        else if standing == .UNDECIDED, let live { standing = live ? .YES : .NO }
        else if standing == .YES && (live == false || movingFast) { standing = .NO }
        return standing == .NO && live == true && !movingFast && readingMs > rideStartMs && rideId != stopTriedRide
    }

    /// The service is about to stop this ride because it charges: this rule doesn't end it again.
    public func stopTried(_ rideId: String?) { stopTriedRide = rideId }

    /// The last charging reading's time, -1 for none.
    public var chargingSeenMs: Int64 { seenMs }

    /// The wait as waitKey saves it ("boot;elapsed;C|E;profile"), or nil with none.
    public func savedWait(bootCount: Int, charging: Bool) -> String? {
        seenMs < 0 ? nil : "\(bootCount);\(seenMs);\(charging ? "C" : "E");\(chargingProfile)"
    }

    /// Whether to save the wait now.
    public static func saveDue(seenMs: Int64, savedMs: Int64, savedCharging: Bool, live: Bool?) -> Bool {
        if seenMs < 0 { return false }
        let charging = live == true
        if savedMs < 0 || charging != savedCharging { return true }
        return charging ? seenMs - savedMs >= saveEveryMs : seenMs != savedMs
    }

    /// A new service picks up the wait a previous one saved in this boot. Returns whether it took it.
    public func restoreWait(_ saved: String?, bootCount: Int, nowMs: Int64) -> Bool {
        guard let saved, bootCount >= 0, seenMs < 0 else { return false }
        let f = Self.split(saved, limit: 4)
        guard f.count == 4, f[2] == "C" || f[2] == "E" else { return false }
        guard let seen = Self.javaLong(f[1]), let boot = Self.javaLong(f[0]), boot >= Int64(Int32.min), boot <= Int64(Int32.max) else { return false }
        if boot != Int64(bootCount) || seen < 0 || seen > nowMs { return false }
        chargingProfile = f[3]; seenMs = f[2] == "C" ? Swift.min(nowMs, seen + Self.saveEveryMs) : seen
        return true
    }

    /// Whether Record rides automatically waits now for this scooter: charging, or within settleMs, unless ridden off fast.
    public func blocksAutoRecord(profile: String?, nowMs: Int64, movingFast: Bool) -> Bool {
        let p = profile ?? ""
        return !movingFast && p == chargingProfile && seenMs >= 0 && nowMs >= seenMs && nowMs - seenMs < Self.settleMs
    }

    /// String.split(";", limit): at most `limit` parts, the last keeping the rest.
    private static func split(_ text: String, limit: Int) -> [String] {
        var parts: [String] = [], rest = Substring(text)
        while parts.count < limit - 1, let at = rest.firstIndex(of: ";") {
            parts.append(String(rest[..<at])); rest = rest[rest.index(after: at)...]
        }
        parts.append(String(rest))
        return parts
    }
    /// Long.parseLong: an optional sign and decimal digits, nothing else.
    private static func javaLong(_ text: String) -> Int64? {
        var body = Substring(text)
        if body.first == "+" || body.first == "-" { body = body.dropFirst() }
        guard !body.isEmpty, body.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int64(text.first == "+" ? String(text.dropFirst()) : text)
    }
}

/// The count of recordings that ended by themselves, which a riding mode compares with the count when it opened. A
/// counted end is known by its ride's id in a fixed-size Bloom filter (8192 bits, 6 probes from the id's SHA-256), saved
/// with the count as Base64 of the filter's little-endian bytes (java.util.BitSet.toByteArray), so the saved form is the
/// same on Android and iPhone.
public final class RideAutoEnds {
    /// The saved count and filter, written together.
    public protocol Store: AnyObject {
        var count: Int64 { get }
        var counted: String? { get }
        func save(count: Int64, counted: String)
    }

    static let bits = 1 << 13, probes = 6
    private let store: Store

    public init(store: Store) { self.store = store }

    public var count: Int64 { store.count }

    /// The journal has written this ride's automatic STOP. Always one more, whatever the filter says.
    public func stopped(_ rideId: String) {
        var filter = self.filter()
        Self.mark(&filter, rideId)
        store.save(count: store.count + 1, counted: Self.encode(filter))
    }

    /// When the service loads: counts the journals' automatic STOPs for rides not counted yet.
    public func reconcile(_ automaticStops: [String]) {
        let filter = self.filter()
        var updated = filter, found: Int64 = 0
        for rideId in automaticStops where !Self.counted(filter, rideId) { found += 1; Self.mark(&updated, rideId) }
        if found > 0 { store.save(count: store.count + found, counted: Self.encode(updated)) }
    }

    /// The filter's bytes, little-endian bit order; a damaged save reads as empty.
    private func filter() -> [UInt8] {
        let empty = [UInt8](repeating: 0, count: Self.bits / 8)
        guard let saved = store.counted, !saved.isEmpty, let data = Self.decode(saved) else { return empty }
        return data.count >= empty.count ? data : data + [UInt8](repeating: 0, count: empty.count - data.count)
    }
    private static func encode(_ filter: [UInt8]) -> String {
        var end = filter.count
        while end > 0 && filter[end - 1] == 0 { end -= 1 }
        return Data(filter[0..<end]).base64EncodedString()
    }
    /// java.util.Base64's basic decoder: padding optional, anything outside the alphabet refused.
    private static func decode(_ text: String) -> [UInt8]? {
        var padded = text
        if !padded.hasSuffix("=") { while padded.utf8.count % 4 != 0 { padded += "=" } }
        return Data(base64Encoded: padded).map { [UInt8]($0) }
    }
    private static func counted(_ filter: [UInt8], _ rideId: String) -> Bool {
        probeBits(rideId).allSatisfy { filter[$0 >> 3] & (1 << UInt8($0 & 7)) != 0 }
    }
    private static func mark(_ filter: inout [UInt8], _ rideId: String) {
        for bit in probeBits(rideId) { filter[bit >> 3] |= 1 << UInt8(bit & 7) }
    }
    /// The filter positions for an id, from its SHA-256.
    static func probeBits(_ rideId: String) -> [Int] {
        let input = Array(rideId.utf8)
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(input, CC_LONG(input.count), &digest)
        #else
        let digest = LinuxTestSHA256.hash(input)   // Linux CI only (LinuxTestCrypto.swift)
        #endif
        return (0..<probes).map { i in ((Int(digest[2 * i]) << 8) | Int(digest[2 * i + 1])) & (bits - 1) }
    }
}
