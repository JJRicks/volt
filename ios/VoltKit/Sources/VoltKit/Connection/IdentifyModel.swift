// Android's Identify (BleController.identifyModel, scan(mac), connectDiscovered, remember): for a connected scooter
// whose model Volt can't tell from its serial or a saved advertisement, an intentional disconnect, an 8 s scan for that
// scooter only, reading the model ID its advertisement carries, then the ordinary keyed connection. It sends no
// scooter command of its own. Shown as the Controls page's "Identify" pill on the "Limited controls on this model"
// banner (MainActivity.ControlsScreen: readOnlyBanner and its identifyAction, both while limitedBanner()). Since 2.0.8
// (#965, owner Dec 7 2026) the banner shows only while the model can't be told: not identified yet, or (#979) its
// advertised Model ID conflicts with its serial's family. It always carries the pill: a conflicting model's scan reads
// the Model ID again.

import Foundation

public enum IdentifyModel {
    /// BleController.scan(only): a scan for one saved scooter ends after 8 s (14 s for discovery).
    public static let scanMs: Int64 = 8000

    /// BleController.limitedBanner: a ready link to a model Volt can't identify yet, or whose advertised Model ID conflicts
    /// with its serial (ModelRegistry.limitedBanner, #979). The Controls pages' banner and its Identify pill both follow it.
    /// An identified model never shows the banner, whatever Volt maps for it (owner, Dec 7 2026), nor does a UT5 MAX an
    /// advertisement disagrees with (its controls stay); before 2.0.8 every model outside the UT5 MAX layer did.
    public static func limited(_ d: DeviceDescriptor?, ready: Bool) -> Bool {
        ready && ModelRegistry.limitedBanner(d)
    }

    /// BleController.modelUnidentified: the shared layer, no identity conflict, and no advertised model ID yet. The
    /// Compatibility page's Identify (CompatibilityPanel) and its Run check follow it; the Controls banner doesn't.
    public static func offered(_ d: DeviceDescriptor?) -> Bool {
        guard let d else { return false }
        let r = ModelRegistry.resolve(d)
        return r.layer == .shared && !r.conflict && d.pidSource != .advertised
    }

    /// identifyModel's refusals, in its order. The simulation's ("unavailable in simulation") never shows: the pill is
    /// offered only for a real scooter. Android's compatibility-check refusal has no iPhone counterpart yet.
    public enum Refusal: Equatable, Sendable {
        case simulation, recording, changeInProgress, checking, noScooter, connectFirst

        public var words: String {
            switch self {
            case .simulation: return ""
            case .recording: return TextCatalog.string("ble_stop_recording_first")
            case .changeInProgress: return TextCatalog.string("ble_wait_current_change")
            case .checking: return TextCatalog.string("ble_stop_check_first")
            case .noScooter: return TextCatalog.string("common_no_scooter")
            case .connectFirst: return TextCatalog.string("ble_connect_first")
            }
        }
    }

    /// - Parameters:
    ///   - recording: BleController's recording flag (a ride, a charge recording or a measuring hold).
    ///   - changing: a setting change or lock is still in progress (mutation != null).
    ///   - checking: a compatibility check is running (discovering): Stop it first.
    ///   - configured: the active scooter exists and has its owner key (Profile.configured()).
    ///   - known: this phone can find the scooter again (Android: a saved MAC; here a peripheral identifier or address).
    public static func refusal(simulating: Bool, recording: Bool, changing: Bool, checking: Bool = false, configured: Bool, known: Bool) -> Refusal? {
        if simulating { return .simulation }
        if recording { return .recording }
        if changing { return .changeInProgress }
        if checking { return .checking }
        if !configured { return .noScooter }
        if !known { return .connectFirst }
        return nil
    }

    /// remember(): the model ID read by this scan is kept once the owner check passed and the serial matches the saved
    /// one (FindNearby.captureModelId: not a fallback ID that disagrees with the serial). Then "Model ID captured".
    public static func captured(advertisedPid: String?, marker: Int, serial: String?, savedSerial: String?) -> Bool {
        guard let serial, !serial.isEmpty, serial == savedSerial else { return false }
        return FindNearby.captureModelId(advertisedPid, marker: marker, serial: serial)
    }

    /// The notice after Identify: on the reconnect's first ready link, or when the scan ends without the model ID.
    public static var capturedWords: String { TextCatalog.string("ble_model_id_captured") }
    public static var notCapturedWords: String { TextCatalog.string("ble_model_id_not_captured") }
    /// The banner and its pill (MainActivity.ControlsScreen).
    public static var bannerWords: String { TextCatalog.string("ble_limited_model") }
    public static var pillWords: String { TextCatalog.string("main_controls_identify") }
    public static var pillDescription: String { TextCatalog.string("main_controls_identify_description") }
}
