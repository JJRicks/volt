import Foundation

// A scooter's Bluetooth hardware address, as its advertisement's manufacturer data carries it (bytes 3-8, after the
// marker and the model ID: AdvertisedIdentity.hardwareAddress). CoreBluetooth never exposes a MAC, so this is how a
// saved scooter is recognised before connecting. The byte order isn't confirmed on hardware yet, so two addresses
// match in either order (as volt-probe's --mac does). Keep addresses out of logs: description hides them.

public struct HardwareAddress: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let bytes: [UInt8]

    public init?(bytes: [UInt8]) {
        guard bytes.count == 6 else { return nil }
        self.bytes = bytes
    }

    /// "AA:BB:CC:DD:EE:FF", "AA-BB-…", or twelve hex digits; any case; surrounding whitespace ignored.
    public init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [Substring]
        if trimmed.contains(":") { parts = trimmed.split(separator: ":", omittingEmptySubsequences: false) }
        else if trimmed.contains("-") { parts = trimmed.split(separator: "-", omittingEmptySubsequences: false) }
        else {
            // ASCII hex first: stepping two characters at a time is only safe once every character is one byte.
            guard trimmed.utf8.count == 12, trimmed.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }) else { return nil }
            var chunks: [Substring] = []
            var index = trimmed.startIndex
            while index < trimmed.endIndex {
                let next = trimmed.index(index, offsetBy: 2)
                chunks.append(trimmed[index..<next])
                index = next
            }
            parts = chunks
        }
        guard parts.count == 6 else { return nil }
        var bytes: [UInt8] = []
        for part in parts {
            guard part.utf8.count == 2, part.unicodeScalars.allSatisfy({ $0.properties.isASCIIHexDigit }),
                  let byte = UInt8(part, radix: 16) else { return nil }
            bytes.append(byte)
        }
        self.bytes = bytes
    }

    /// From an advertisement's manufacturer data (CBAdvertisementDataManufacturerDataKey's bytes).
    public init?(manufacturerData: [UInt8]) {
        guard let bytes = AdvertisedIdentity.hardwareAddress(manufacturerData: manufacturerData) else { return nil }
        self.init(bytes: bytes)
    }

    /// Upper-case, colon-separated, in the order given. Stored with a saved scooter; never logged.
    public var text: String { bytes.map { Hex.string([$0]).uppercased() }.joined(separator: ":") }

    /// The same address in either byte order.
    public func matches(_ other: HardwareAddress) -> Bool { bytes == other.bytes || bytes == other.bytes.reversed() }

    public var description: String { "HardwareAddress(hidden)" }
    public var debugDescription: String { description }
}
