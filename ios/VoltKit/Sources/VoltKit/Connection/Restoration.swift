// iPhone only: CoreBluetooth's state restoration (Android's foreground service never needs it). iOS may end Volt while
// it is out of sight; with a restore identifier on its one central, iOS keeps Volt's pending connect and its subscribed
// notifications after Volt is gone and relaunches Volt in the background when one of them has an event. These are the
// decisions around that relaunch, free of CoreBluetooth so they're tested everywhere:
//
// - RestoredLink: how a restored peripheral is taken back (re-attached and read, never a new command);
// - Relaunch: which restored peripheral is the active scooter's (only that one is kept, by its saved identifier: a key
//   is never offered to anything else), which are let go, and whether Volt connects, by Android's applyWorkPolicy.
//
// What iOS documents (TN3115, the Core Bluetooth programming guide): a relaunch follows the app being removed from
// memory or crashing; never a force quit from the app switcher, nor (since iOS 26, without AccessorySetupKit) a
// Bluetooth toggle in Settings or Control Center; after a restart, not before the first unlock. The relaunched app has
// about ten seconds of background time.

import Foundation

public enum RestoredLink {
    /// The restored peripheral's connection, as CBPeripheralState gives it.
    public enum State: Equatable, Sendable { case disconnected, connecting, connected, disconnecting }

    /// What taking it back needs next.
    public enum Step: Equatable, Sendable {
        /// Not connected (or iOS was still connecting): a pending connect, as any connect, which never times out.
        case connect
        /// Connected, the scooter's service not known on this peripheral object: discover it.
        case discoverServices
        /// The service known, its two characteristics not both: discover them.
        case discoverCharacteristics
        /// Both known, status notifications off: turn them on (the same subscription every connect makes).
        case subscribe
        /// Connected and subscribed already (the subscription iOS kept): ready for a session at once.
        case ready
    }

    public static func step(_ state: State, hasService: Bool, hasCharacteristics: Bool, notifying: Bool) -> Step {
        guard state == .connected else { return .connect }
        guard hasService else { return .discoverServices }
        guard hasCharacteristics else { return .discoverCharacteristics }
        return notifying ? .ready : .subscribe
    }
}

public enum Relaunch {
    /// What the app knows when iOS relaunches it for Bluetooth.
    public struct Facts: Equatable, Sendable {
        /// The peripherals iOS restored (CBCentralManagerRestoredStatePeripheralsKey), by their per-app identifiers.
        public var restored: [UUID]
        /// The active saved scooter's identifier on this phone (SavedScooter.peripheralID), nil when it has none.
        public var activePeripheral: UUID?
        /// The active saved scooter's key: there, none, or not readable now (the Keychain before the first unlock).
        public var key: OwnerKeyStore.KeyState
        /// A ride was recording when Volt ended (RideController's recovery found it unfinished).
        public var recording: Bool
        /// Android's background_connection and auto_connect.
        public var backgroundConnection: Bool
        public var autoConnect: Bool
        public init(restored: [UUID], activePeripheral: UUID?, key: OwnerKeyStore.KeyState, recording: Bool,
                    backgroundConnection: Bool, autoConnect: Bool) {
            self.restored = restored; self.activePeripheral = activePeripheral; self.key = key; self.recording = recording
            self.backgroundConnection = backgroundConnection; self.autoConnect = autoConnect
        }
    }

    public struct Plan: Equatable, Sendable {
        /// The restored peripheral that is the active scooter's, taken back by its connection (nil: none).
        public var adopt: UUID?
        /// Restored peripherals that aren't the active scooter's: their connections are cancelled, nothing is sent.
        public var release: [UUID]
        /// Connect to the active scooter now (connectLast).
        public var connect: Bool
        public init(adopt: UUID?, release: [UUID], connect: Bool) { self.adopt = adopt; self.release = release; self.connect = connect }
    }

    /// The relaunch's plan. A restored peripheral is kept only when its identifier is the active scooter's saved one;
    /// anything else is let go (its address and serial can't be checked before connecting, and a key is never offered
    /// on a guess). Volt connects when it takes the active scooter's peripheral back, or by Android's applyWorkPolicy
    /// with Volt out of sight: a recording ride (`isRecording() && !connected`), or the Background connection with
    /// auto_connect. Without a key at all, nothing connects (connectLast's notConfigured); a key that can't be read yet
    /// still counts (it is there, the phone is locked).
    public static func plan(_ f: Facts) -> Plan {
        let mine = f.activePeripheral.flatMap { id in f.restored.contains(id) ? id : nil }
        let others = f.restored.filter { $0 != mine }
        guard f.key != .absent else { return Plan(adopt: nil, release: f.restored, connect: false) }
        let byPolicy = f.recording || (f.backgroundConnection && f.autoConnect)
        return Plan(adopt: mine, release: others, connect: mine != nil || byPolicy)
    }
}
