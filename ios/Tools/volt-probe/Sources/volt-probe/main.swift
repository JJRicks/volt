// volt-probe: a read-only scooter session from a Mac (CoreBluetooth, the same stack as iOS). It opens the owner
// check with a key read from standard input, reads the scooter's status for a while and prints its readings.
// Writes are limited to the owner check, its challenge reply and read requests (ReadOnlyAllowList), checked twice
// at the radio boundary. See ios/README.md, "volt-probe".
import Darwin
import Foundation
import ProbeCore
import VoltBLE
import VoltKit

setvbuf(stdout, nil, _IOLBF, 0)

func stamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f.string(from: Date())
}
func say(_ text: String) { print("[\(stamp())] \(text)") }
func complain(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

let options: ProbeOptions
do {
    options = try ProbeOptions.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    complain("\(error)\n\n\(ProbeOptions.usage)")
    exit(2)
}
if options.help { print(ProbeOptions.usage); exit(0) }

/// One line from the terminal with echo off, or from piped standard input. Never printed.
func readKeyLine() -> String? {
    if isatty(STDIN_FILENO) != 0 {
        var buffer = [CChar](repeating: 0, count: 128)
        defer { for i in buffer.indices { buffer[i] = 0 } }
        guard readpassphrase("Owner key (12 hex characters, hidden): ", &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else { return nil }
        return String(cString: buffer)
    }
    return readLine(strippingNewline: true)
}

guard let owner = readKeyLine().flatMap(KeyInput.parse) else {
    complain(KeyInput.refusal)
    exit(2)
}

/// A yes/no question on the terminal itself (standard input may be the piped key).
func askTerminal(_ question: String) -> Bool {
    guard let tty = fopen("/dev/tty", "r+") else { return false }
    defer { fclose(tty) }
    fputs(question, tty)
    fflush(tty)
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer { free(line) }
    guard getline(&line, &capacity, tty) > 0, let line else { return false }
    return ScooterPicker.confirmed(String(cString: line))
}

final class Probe {
    let owner: OwnerIdentity
    let options: ProbeOptions
    let link = BluetoothScooterLink()
    let scheduler = DispatchScheduler()
    var session: Session?
    var guarded: AllowListedLink?
    var sightings: [ScooterSighting] = []
    var target: ScooterSighting?
    var connectedIdentifier: UUID?
    var reachedReady = false
    var sessionFailed = false
    var finished = false
    var readingStarted = false

    init(owner: OwnerIdentity, options: ProbeOptions) {
        self.owner = owner
        self.options = options
        // Second guard at the radio boundary, whatever built the frame.
        link.writeFilter = { ReadOnlyAllowList.permits($0) }
        link.onBluetoothUnavailable = { [unowned self] error in
            switch error {
            case .bluetoothUnauthorized: say("Bluetooth isn't allowed for this app: System Settings > Privacy & Security > Bluetooth.")
            case .bluetoothOff: say("Bluetooth is off on this Mac.")
            default: say("Bluetooth LE isn't available here.")
            }
            self.finish()
        }
        link.onBluetoothReady = { [unowned self] in self.start() }
        link.onSighting = { [unowned self] sighting in
            if !self.sightings.contains(where: { $0.identifier == sighting.identifier }) {
                let matched = self.options.mac.map { MacAddress.matches(sighting.hardwareAddress, $0) } ?? false
                say("found: \(sighting.name.isEmpty ? "(no name)" : sighting.name)  RSSI \(sighting.rssi)"
                    + (sighting.advertised.map { "  model ID \($0.pid)" } ?? "") + (matched ? "  (matches --mac)" : ""))
                self.sightings.append(sighting)
            }
        }
        link.onConnected = { say("connected; turning on status notifications…") }
        link.onReady = { [unowned self] in self.openSession() }
        link.onReceive = { [unowned self] bytes in self.session?.linkReceived(bytes) }
        link.onWriteFinished = { [unowned self] ok in self.session?.linkWriteFinished(success: ok) }
        link.onLost = { [unowned self] error in
            if let session = self.session { session.linkLost() } else {
                say("link failed\(error.map { ": \($0)" } ?? "")")
                self.finish()
            }
        }
    }

    func start() {
        if let id = options.peripheral {
            guard let known = link.known(id) else {
                say("This Mac doesn't know a scooter with that identifier. Run once with --name first.")
                finish(); return
            }
            say("connecting to the saved scooter \(known.name ?? "(no name)")…")
            connectedIdentifier = known.identifier
            link.connect(known)
            scheduleConnectTimeout()
            return
        }
        say("scanning \(options.scanSeconds) s for scooters (names containing NAVEE)…")
        link.startScan()
        scheduler.after(Int64(options.scanSeconds) * 1000) { [unowned self] in self.choose() }
    }

    func choose() {
        link.stopScan()
        let pick = ScooterPicker.pick(sightings.map { Sighting(name: $0.name, rssi: $0.rssi, hardwareAddress: $0.hardwareAddress) },
                                      name: options.name, mac: options.mac)
        switch pick {
        case .none:
            say(options.mac != nil ? "No scooter advertising that address was found (nothing sent)."
                : options.name == nil ? "No scooter found. Is it on, near the Mac, and disconnected from the phone?"
                : "No scooter named exactly \"\(options.name!)\" was found (names change; try --mac).")
            finish(); return
        case .ambiguous(let count):
            say("\(count) scooters advertise that name: nothing sent. Use --mac (or --peripheral) to say which one.")
            finish(); return
        case .named(let index):
            target = sightings[index]
        case .confirm(let index):
            let s = sightings[index]
            guard askTerminal("Offer the owner key to \"\(s.name)\" (RSSI \(s.rssi))? A reset scooter would take the key. [y/N] ") else {
                say("Not confirmed: nothing sent. Use --name to name the scooter.")
                finish(); return
            }
            target = s
        }
        say("connecting to \(target!.name)…")
        connectedIdentifier = target!.identifier
        link.connect(target!.peripheral)
        scheduleConnectTimeout()
    }

    func scheduleConnectTimeout() {
        scheduler.after(20_000) { [unowned self] in
            if self.session == nil && !self.finished { say("connect timed out after 20 s"); self.finish() }
        }
    }

    func openSession() {
        guard session == nil else { return }
        let guarded = AllowListedLink(link)
        guarded.onRefused = { reason in say("refused a write (\(reason)): nothing sent") }
        let session = Session(owner: owner, role: options.role, expectedSerial: options.serial,
                              advertisedPid: target?.advertised?.pid, link: guarded, scheduler: scheduler)
        guarded.session = session
        session.delegate = self
        self.guarded = guarded
        self.session = session
        say("notifications on; starting the owner check (key not shown)")
        session.linkReady()
        scheduler.after(25_000) { [unowned self] in
            if !self.reachedReady && !self.finished { say("the session didn't open within 25 s"); self.finish() }
        }
    }

    func startReading() {
        guard !readingStarted else { return }
        readingStarted = true
        say("reading for \(options.seconds) s…")
        for second in stride(from: 10, to: options.seconds, by: 10) {
            scheduler.after(Int64(second) * 1000) { [unowned self] in
                guard !self.finished, let telemetry = self.session?.telemetry else { return }
                let summary = ["battery_percent", "voltage_v", "current_a", "speed_kmh", "lock_status", "odometer_km"]
                    .compactMap { key in telemetry.metric(key)?.value.map { "\(key)=\($0)" } }.joined(separator: "  ")
                say("+\(second) s · \(summary)")
            }
        }
        scheduler.after(Int64(options.seconds) * 1000) { [unowned self] in self.finish() }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        if let session {
            session.close()
            say("readings:")
            for line in ReadingsReport.lines(session.telemetry) { print(line) }
            if let serial = session.serial { say("serial \(serial) · owner check: \(session.ownerCheckVariant)") }
            if let refused = guarded?.refused, refused > 0 { say("writes refused by the allow-list: \(refused)") }
        } else {
            link.close()
        }
        if let connectedIdentifier { say("this scooter's identifier on this Mac (for --peripheral): \(connectedIdentifier.uuidString)") }
        // Let the disconnect go out before exiting.
        scheduler.after(500) { exit(self.reachedReady && !self.sessionFailed ? 0 : 1) }
    }
}

extension Probe: SessionDelegate {
    func sessionStateChanged(_ session: Session) {
        say(ReadingsReport.describe(session.state))
        switch session.state {
        case .ready: reachedReady = true; startReading()
        case .failed: sessionFailed = true; finish()
        default: break
        }
    }
    func sessionEvent(_ session: Session, _ text: String) { say(text) }
}

let probe = Probe(owner: owner, options: options)
dispatchMain()
