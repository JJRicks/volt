// The CoreBluetooth transport behind VoltKit's ScooterLink (iPhone and Mac): scan, connect, find the scooter's
// service, turn on status notifications and write frames. It holds no scooter logic; the Session does.
//
// From the Mac probes of a UT5 MAX (Dec 2026): the scooter does NOT advertise its service UUID, so a scan can't filter
// by service, and its advertised name changes (a custom name, later plain "NAVEE"), so a name is no stable key.
// CoreBluetooth exposes no MAC through CBPeripheral, but the scooter's manufacturer data carries it (marker, model
// ID, then six address bytes), so a saved scooter can be matched by that address before connecting, by the saved
// peripheral identifier, and by its serial after the owner check.
#if canImport(CoreBluetooth)
import CoreBluetooth
import Foundation
import VoltKit

public enum ScooterGATT {
    public static let service = CBUUID(string: ScooterServices.service)
    public static let command = CBUUID(string: ScooterServices.command)
    public static let status = CBUUID(string: ScooterServices.status)
}

/// One scooter seen in a scan.
public struct ScooterSighting {
    public let peripheral: CBPeripheral
    public var identifier: UUID { peripheral.identifier }
    public let name: String
    public let rssi: Int
    public let advertisesService: Bool
    /// The Model ID from the advertisement's manufacturer data, if any (AdvertisedIdentity).
    public let advertised: AdvertisedIdentity.Result?
    /// The hardware address from the manufacturer data (AdvertisedIdentity.hardwareAddress), for matching a saved
    /// scooter. Never logged or printed.
    public let hardwareAddress: [UInt8]?
}

public final class BluetoothScooterLink: NSObject, ScooterLink {
    public enum LinkError: Error, Equatable {
        case bluetoothOff, bluetoothUnauthorized, bluetoothUnsupported
        /// The connect failed (didFailToConnect), the link dropped (didDisconnect with an error), notifications
        /// failed: each with CoreBluetooth's error code (CBError or CBATTError), -1 without one.
        case connectFailed(Int), disconnected(Int), serviceMissing(Int), notificationsFailed(Int), writeRefused
        /// Discovery succeeded and the scooter's service or a characteristic isn't there (ScooterServices.Verdict):
        /// not a NAVEE scooter's link. Android's "Unsupported scooter", with BleController's code.
        case unsupported(Int)

        /// The error's code, for the connection log's status_code (Android's GATT status).
        public static func code(_ error: Error?) -> Int { error.map { ($0 as NSError).code } ?? -1 }
    }

    /// The link's ATT MTU as CoreBluetooth negotiated it (the longest write without response plus its 3-byte header),
    /// from the last link that came up; nil before any did.
    public private(set) var mtu: Int?

    /// Called on the link's queue.
    public var onBluetoothReady: (() -> Void)?
    public var onBluetoothUnavailable: ((LinkError) -> Void)?
    public var onSighting: ((ScooterSighting) -> Void)?
    /// Whether a peripheral, or the address its manufacturer data carries, is a saved scooter's: its packets are
    /// reported even without the NAVEE name, service or a listed model ID (BleController.scan's `known`).
    public var isKnown: ((UUID, [UInt8]?) -> Bool)?
    public var onConnected: (() -> Void)?
    /// Notifications are on: the session may start.
    public var onReady: (() -> Void)?
    public var onReceive: (([UInt8]) -> Void)?
    public var onWriteFinished: ((Bool) -> Void)?
    public var onLost: ((LinkError?) -> Void)?
    /// The last disconnect, as Release this scooter's quick-drop rule reads it (OwnerRelease.afterDrop): set just before
    /// onLost. Never holds a payload or an address.
    public private(set) var lastDrop: LinkDrop?
    /// Checked at the radio boundary for every frame. A frame it refuses is never written (onWriteFinished(false)).
    public var writeFilter: (([UInt8]) -> Bool)?
    /// iOS relaunched the app and restored these peripherals (state restoration: the pending connect and the
    /// subscription it kept after ending the app). Called once, before Bluetooth's state, on the link's queue. The
    /// peripherals are only held: nothing is connected, read or written until the app picks one (connect).
    public var onRestore: (([CBPeripheral]) -> Void)?
    /// The restored peripherals, by identifier, until the app takes one or lets it go.
    public private(set) var restored: [UUID: CBPeripheral] = [:]

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var command: CBCharacteristic?
    private var statusCharacteristic: CBCharacteristic?
    private var awaitingWriteReady = false
    private var closed = false
    private let queue: DispatchQueue

    /// - Parameter restoreIdentifier: opts this central in to state restoration (iOS). The app makes one such central per
    ///   process, before anything else touches Bluetooth; a second one with the same identifier would break restoration.
    public init(queue: DispatchQueue = .main, restoreIdentifier: String? = nil) {
        self.queue = queue
        super.init()
        var options: [String: Any] = [:]
        #if os(iOS)
        if let restoreIdentifier { options[CBCentralManagerOptionRestoreIdentifierKey] = restoreIdentifier }
        #endif
        central = CBCentralManager(delegate: self, queue: queue, options: options.isEmpty ? nil : options)
    }

    /// Foreground scan with no service filter (the scooter doesn't advertise its service). Sightings are reported as
    /// ScooterAdvertisement.isScooter decides: a "navee" name, the service, or a listed model ID with an address.
    /// - Parameter everyPacket: report every packet rather than one per peripheral (Identify's scan, which waits for a
    ///   packet carrying the model ID, as Android's scan sees every packet). Only for a bounded scan.
    public func startScan(everyPacket: Bool = false) {
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: everyPacket])
    }

    public func stopScan() { central.stopScan() }

    /// A scooter this Mac or iPhone has connected to before, by its per-app identifier.
    public func known(_ identifier: UUID) -> CBPeripheral? {
        central.retrievePeripherals(withIdentifiers: [identifier]).first
    }

    /// Connects, or takes a restored peripheral back: one still connected (with the service, characteristics and
    /// subscription iOS kept) goes on from the step it needs (RestoredLink.step), never a new command; otherwise a
    /// pending connect, which never times out.
    public func connect(_ target: CBPeripheral) {
        closed = false
        peripheral = target
        target.delegate = self
        restored[target.identifier] = nil
        command = nil
        statusCharacteristic = nil
        let service = target.services?.first { $0.uuid == ScooterGATT.service }
        let cmd = service?.characteristics?.first { $0.uuid == ScooterGATT.command }
        let status = service?.characteristics?.first { $0.uuid == ScooterGATT.status }
        let step = RestoredLink.step(Self.state(target.state), hasService: service != nil, hasCharacteristics: cmd != nil && status != nil,
                                     notifying: status?.isNotifying == true)
        switch step {
        case .connect: central.connect(target, options: nil)
        case .discoverServices:
            mtu = target.maximumWriteValueLength(for: .withoutResponse) + 3
            onConnected?()
            target.discoverServices([ScooterGATT.service])
        case .discoverCharacteristics:
            mtu = target.maximumWriteValueLength(for: .withoutResponse) + 3
            onConnected?()
            if let service { target.discoverCharacteristics([ScooterGATT.command, ScooterGATT.status], for: service) }
        case .subscribe, .ready:
            command = cmd
            statusCharacteristic = status
            // A restored link still connected has its MTU already (#809 r2: a restored subscribed link had none).
            mtu = target.maximumWriteValueLength(for: .withoutResponse) + 3
            onConnected?()
            if step == .ready {
                queue.async { [weak self] in self?.onReady?() }
            } else if let status {
                target.setNotifyValue(true, for: status)
            }
        }
    }

    /// Lets a restored peripheral go (not the app's scooter): its connection is cancelled; nothing is sent to it.
    public func release(_ identifier: UUID) {
        guard let p = restored.removeValue(forKey: identifier) else { return }
        central.cancelPeripheralConnection(p)
    }

    static func state(_ s: CBPeripheralState) -> RestoredLink.State {
        switch s {
        case .connected: return .connected
        case .connecting: return .connecting
        case .disconnecting: return .disconnecting
        default: return .disconnected
        }
    }

    // MARK: ScooterLink

    public func write(_ frame: OutboundFrame) {
        guard !closed, let peripheral, let command else { finishWrite(false); return }
        let bytes = frame.bytes
        if let writeFilter, !writeFilter(bytes) { finishWrite(false); return }
        // As Volt on Android: write without response when the characteristic offers it, but only when the frame fits
        // one write (Android asks for a 185-byte MTU; iOS negotiates its own). A 24-byte challenge reply doesn't fit
        // the default 20 bytes, so it goes as a write with response, which CoreBluetooth can split.
        if command.properties.contains(.writeWithoutResponse)
            && peripheral.maximumWriteValueLength(for: .withoutResponse) >= bytes.count {
            peripheral.writeValue(Data(bytes), for: command, type: .withoutResponse)
            if peripheral.canSendWriteWithoutResponse { finishWrite(true) } else { awaitingWriteReady = true }
        } else if command.properties.contains(.write) {
            peripheral.writeValue(Data(bytes), for: command, type: .withResponse)
        } else {
            finishWrite(false)
        }
    }

    public func close() {
        closed = true
        central.stopScan()
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }

    private func finishWrite(_ success: Bool) {
        queue.async { [weak self] in self?.onWriteFinished?(success) }
    }
}

extension BluetoothScooterLink: CBCentralManagerDelegate {
    #if os(iOS)
    /// The first call of a relaunch for Bluetooth: the peripherals iOS kept. Each gets this delegate (so its events
    /// aren't lost) and waits in `restored` for the app.
    public func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        for p in peripherals {
            p.delegate = self
            restored[p.identifier] = p
        }
        onRestore?(peripherals)
    }
    #endif

    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: onBluetoothReady?()
        case .unauthorized: onBluetoothUnavailable?(.bluetoothUnauthorized)
        case .poweredOff: onBluetoothUnavailable?(.bluetoothOff)
        case .unsupported: onBluetoothUnavailable?(.bluetoothUnsupported)
        default: break
        }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any],
                               rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let services = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let advertises = services.contains(ScooterGATT.service)
        let manufacturer = (ad[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
        let known = isKnown?(p.identifier, manufacturer) ?? false
        guard ScooterAdvertisement.reported(name: name, advertisesService: advertises, manufacturerData: manufacturer, known: known) else { return }
        onSighting?(ScooterSighting(peripheral: p, name: name, rssi: rssi.intValue, advertisesService: advertises,
                                    advertised: manufacturer.flatMap { AdvertisedIdentity.parse(manufacturerData: $0) },
                                    hardwareAddress: manufacturer.flatMap { AdvertisedIdentity.hardwareAddress(manufacturerData: $0) }))
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p == peripheral else { return }
        mtu = p.maximumWriteValueLength(for: .withoutResponse) + 3
        onConnected?()
        p.discoverServices([ScooterGATT.service])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        onLost?(.connectFailed(LinkError.code(error)))
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        lastDrop = LinkDrop.of(error.flatMap { ($0 as? CBError)?.code.rawValue }, closedByUs: closed, adapterOn: c.state == .poweredOn)
        command = nil
        statusCharacteristic = nil
        onLost?(error.map { .disconnected(LinkError.code($0)) })
    }
}

extension BluetoothScooterLink: CBPeripheralDelegate {
    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p == peripheral else { return } // a restored peripheral the app hasn't taken back
        let services = p.services ?? []
        switch ScooterServices.afterServices(failed: error != nil, found: services.map(\.uuid.uuidString)) {
        case .retry: onLost?(.serviceMissing(LinkError.code(error))); close(); return
        case .unsupported(let code): onLost?(.unsupported(code)); close(); return
        case .supported: break
        }
        guard let service = services.first(where: { $0.uuid == ScooterGATT.service }) else {
            onLost?(.serviceMissing(LinkError.code(error))); close(); return
        }
        p.discoverCharacteristics([ScooterGATT.command, ScooterGATT.status], for: service)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard p == peripheral else { return }
        command = service.characteristics?.first { $0.uuid == ScooterGATT.command }
        statusCharacteristic = service.characteristics?.first { $0.uuid == ScooterGATT.status }
        switch ScooterServices.afterCharacteristics(failed: error != nil, found: (service.characteristics ?? []).map(\.uuid.uuidString)) {
        case .retry: onLost?(.serviceMissing(LinkError.code(error))); close(); return
        case .unsupported(let code): onLost?(.unsupported(code)); close(); return
        case .supported: break
        }
        guard command != nil, let statusCharacteristic else { onLost?(.serviceMissing(LinkError.code(error))); close(); return }
        p.setNotifyValue(true, for: statusCharacteristic)
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard p == peripheral, ch.uuid == ScooterGATT.status else { return }
        if let error { onLost?(.notificationsFailed(LinkError.code(error))); close(); return }
        if ch.isNotifying { mtu = p.maximumWriteValueLength(for: .withoutResponse) + 3; onReady?() }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard p == peripheral, ch.uuid == ScooterGATT.status, error == nil, let value = ch.value else { return }
        onReceive?([UInt8](value))
    }

    public func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        guard p == peripheral, ch.uuid == ScooterGATT.command else { return }
        onWriteFinished?(error == nil)
    }

    public func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard p == peripheral, awaitingWriteReady else { return }
        awaitingWriteReady = false
        onWriteFinished?(true)
    }
}

/// How a link ended, in Android's GATT terms (OwnerRelease.afterDrop): CoreBluetooth's peripheralDisconnected with no
/// close of ours is the scooter ending it (native, Android's 19); a connection timeout is a lost link (8); our own close
/// is the phone ending it (22). `atMs` is SessionClock.continuousMs, the session's clock.
public struct LinkDrop: Equatable, Sendable {
    public let native: Bool
    public let code: Int
    public let adapterOn: Bool
    public let atMs: Int64

    public init(native: Bool, code: Int, adapterOn: Bool, atMs: Int64) {
        self.native = native; self.code = code; self.adapterOn = adapterOn; self.atMs = atMs
    }

    /// From CoreBluetooth's error code (CBError.Code's raw value), whether Volt closed the link, and the adapter's state.
    public static func of(_ cbError: Int?, closedByUs: Bool, adapterOn: Bool, atMs: Int64 = SessionClock.continuousMs()) -> LinkDrop {
        if closedByUs { return LinkDrop(native: false, code: OwnerRelease.PHONE_ENDED, adapterOn: adapterOn, atMs: atMs) }
        if cbError == CBError.Code.connectionTimeout.rawValue { return LinkDrop(native: false, code: OwnerRelease.LINK_LOST, adapterOn: adapterOn, atMs: atMs) }
        if cbError == CBError.Code.peripheralDisconnected.rawValue { return LinkDrop(native: true, code: 19, adapterOn: adapterOn, atMs: atMs) }
        return LinkDrop(native: false, code: -1, adapterOn: adapterOn, atMs: atMs)
    }
}
#endif
