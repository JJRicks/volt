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
    public static let service = CBUUID(string: "0000D0FF-3C17-D293-8E48-14FE2E4DA212")
    public static let command = CBUUID(string: "0000B002-0000-1000-8000-00805F9B34FB")
    public static let status = CBUUID(string: "0000B003-0000-1000-8000-00805F9B34FB")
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
        case connectFailed(String), serviceMissing, notificationsFailed(String), writeRefused
    }

    /// Called on the link's queue.
    public var onBluetoothReady: (() -> Void)?
    public var onBluetoothUnavailable: ((LinkError) -> Void)?
    public var onSighting: ((ScooterSighting) -> Void)?
    public var onConnected: (() -> Void)?
    /// Notifications are on: the session may start.
    public var onReady: (() -> Void)?
    public var onReceive: (([UInt8]) -> Void)?
    public var onWriteFinished: ((Bool) -> Void)?
    public var onLost: ((LinkError?) -> Void)?
    /// Checked at the radio boundary for every frame. A frame it refuses is never written (onWriteFinished(false)).
    public var writeFilter: (([UInt8]) -> Bool)?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var command: CBCharacteristic?
    private var statusCharacteristic: CBCharacteristic?
    private var awaitingWriteReady = false
    private var closed = false
    private let queue: DispatchQueue

    public init(queue: DispatchQueue = .main) {
        self.queue = queue
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    /// Foreground scan with no service filter (the scooter doesn't advertise its service). Sightings are reported as
    /// ScooterAdvertisement.isScooter decides: a "navee" name, the service, or a listed model ID with an address.
    public func startScan() {
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    public func stopScan() { central.stopScan() }

    /// A scooter this Mac or iPhone has connected to before, by its per-app identifier.
    public func known(_ identifier: UUID) -> CBPeripheral? {
        central.retrievePeripherals(withIdentifiers: [identifier]).first
    }

    public func connect(_ target: CBPeripheral) {
        closed = false
        peripheral = target
        target.delegate = self
        central.connect(target, options: nil)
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
        guard ScooterAdvertisement.isScooter(name: name, advertisesService: advertises, manufacturerData: manufacturer) else { return }
        onSighting?(ScooterSighting(peripheral: p, name: name, rssi: rssi.intValue, advertisesService: advertises,
                                    advertised: manufacturer.flatMap { AdvertisedIdentity.parse(manufacturerData: $0) },
                                    hardwareAddress: manufacturer.flatMap { AdvertisedIdentity.hardwareAddress(manufacturerData: $0) }))
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p == peripheral else { return }
        onConnected?()
        p.discoverServices([ScooterGATT.service])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        onLost?(.connectFailed(error?.localizedDescription ?? "unknown"))
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == peripheral else { return }
        command = nil
        statusCharacteristic = nil
        onLost?(error.map { .connectFailed($0.localizedDescription) })
    }
}

extension BluetoothScooterLink: CBPeripheralDelegate {
    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = p.services?.first(where: { $0.uuid == ScooterGATT.service }) else {
            onLost?(.serviceMissing); close(); return
        }
        p.discoverCharacteristics([ScooterGATT.command, ScooterGATT.status], for: service)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        command = service.characteristics?.first { $0.uuid == ScooterGATT.command }
        statusCharacteristic = service.characteristics?.first { $0.uuid == ScooterGATT.status }
        guard command != nil, let statusCharacteristic else { onLost?(.serviceMissing); close(); return }
        p.setNotifyValue(true, for: statusCharacteristic)
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == ScooterGATT.status else { return }
        if let error { onLost?(.notificationsFailed(error.localizedDescription)); close(); return }
        if ch.isNotifying { onReady?() }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == ScooterGATT.status, error == nil, let value = ch.value else { return }
        onReceive?([UInt8](value))
    }

    public func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == ScooterGATT.command else { return }
        onWriteFinished?(error == nil)
    }

    public func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        guard awaitingWriteReady else { return }
        awaitingWriteReady = false
        onWriteFinished?(true)
    }
}
#endif
