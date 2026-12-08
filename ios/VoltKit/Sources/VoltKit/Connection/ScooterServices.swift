// What a connected device must offer for Volt to talk to it as a NAVEE scooter (BleController.onServicesDiscovered):
// the scooter's service 0000D0FF-…, with its write (B002) and notify (B003) characteristics. Every NAVEE model Volt
// knows uses this one service (BleController.SERVICE: no per-model table), so the verdict never looks at the model.
//
// Android stops with "Unsupported scooter" and no retry when the service or a characteristic is missing, and also when
// discovery reports any error status. The iPhone stops only when discovery itself succeeded and the parts are missing:
// an error (the link dropping mid-discovery, a transient ATT error) says nothing about the scooter, so it retries like a
// drop. That keeps a supported scooter from ever being stopped by a bad moment (F4's hardware rule).
import Foundation

public enum ScooterServices {
    /// BleController.SERVICE, WRITE and NOTIFY (VoltBLE's ScooterGATT reads these).
    public static let service = "0000D0FF-3C17-D293-8E48-14FE2E4DA212"
    public static let command = "0000B002-0000-1000-8000-00805F9B34FB"
    public static let status = "0000B003-0000-1000-8000-00805F9B34FB"

    public enum Verdict: Equatable, Sendable {
        /// Go on (discover the characteristics, turn on notifications).
        case supported
        /// Not a NAVEE scooter's link: stop with "Unsupported scooter", no retry. The code is what BleController logs:
        /// 0 (GATT_SUCCESS) when the service is missing, -1 when a characteristic is.
        case unsupported(code: Int)
        /// Discovery failed: a drop, reconnect.
        case retry
    }

    /// After service discovery: `failed` when the platform reported an error; `found` the services it reported.
    public static func afterServices(failed: Bool, found: [String]) -> Verdict {
        if failed { return .retry }
        return found.contains { same($0, service) } ? .supported : .unsupported(code: 0)
    }

    /// After characteristic discovery of the scooter's service.
    public static func afterCharacteristics(failed: Bool, found: [String]) -> Verdict {
        if failed { return .retry }
        let both = found.contains { same($0, command) } && found.contains { same($0, status) }
        return both ? .supported : .unsupported(code: -1)
    }

    /// Two UUID strings name the same UUID: case-blind, and a 16- or 32-bit short form (CoreBluetooth's uuidString gives
    /// "B002" for a Bluetooth base UUID) read as the base UUID it stands for.
    public static func same(_ a: String, _ b: String) -> Bool { full(a) == full(b) }

    static func full(_ uuid: String) -> String {
        let u = uuid.uppercased()
        switch u.count {
        case 4: return "0000" + u + "-0000-1000-8000-00805F9B34FB"
        case 8: return u + "-0000-1000-8000-00805F9B34FB"
        default: return u
        }
    }
}
