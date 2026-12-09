// A simulated scooter behind ScooterLink, for tests and (later) the app's Simulation: it runs the owner check as a
// UT5 MAX does (challenge, reply, second owner check), answers read requests with fixed replies, and records every
// frame written to it. It never needs a radio.

public final class SimulatedScooter: ScooterLink {
    /// aes: the extended form (method byte 1); aesLegacy: status + 16-byte challenge only.
    public enum ChallengeStyle { case aes, aesLegacy, xor, none }

    /// Every frame the session wrote, in order.
    public private(set) var written: [OutboundFrame] = []
    public private(set) var closed = false
    /// Replies by read opcode: the data with its status byte first. A missing opcode gets no reply.
    public var replies: [ReadCommand: [UInt8]]
    /// Developer options › Simulated model: the chosen model's rules (SimulationScene sets them), which the session judges
    /// by in place of the serial, advertised ID and firmware it reads, as Android's simulated descriptor. nil: the UT5
    /// MAX simulator as it always was.
    public var simulatedRules: DeviceDescriptor?
    /// Write-without-response pacing: how long a write takes before the transport reports it done.
    public var writeDelayMs: Int64 = 5
    public var replyDelayMs: Int64 = 20
    /// Fragment each reply into chunks of this many bytes (Bluetooth notifications can split frames).
    public var chunkSize = 20
    /// A scooter that ignores reads (to test the silence path).
    public var silent = false
    public weak var session: Session?

    private let ownerBytes: [UInt8]
    private let style: ChallengeStyle
    private let scheduler: SessionScheduler
    private var challenge: [UInt8]?
    private var challengePassed = false

    /// - Parameter owner: the owner key this scooter is bound to, as 12 hex characters.
    /// A made-up UT5 MAX serial (no real scooter's) whose region, characters 8-9, is "US": the official app's USA
    /// bucket (DeviceDescriptor.sku), so Simulation shows Top speed and the other US-bucket controls. Checked against the
    /// Java in ios/Parity/app-v1.json ("simulator").
    public static let defaultSerial = "N2538000US0000001"

    public init(owner ownerHex: String, style: ChallengeStyle = .aes, serial: String = SimulatedScooter.defaultSerial,
                scheduler: SessionScheduler) {
        ownerBytes = Hex.bytes(ownerHex) ?? []
        self.style = style
        self.scheduler = scheduler
        replies = SimulatedScooter.standardReplies(serial: serial)
    }

    public func write(_ frame: OutboundFrame) {
        guard !closed else { return }
        written.append(frame)
        var writeDelay = writeDelayMs
        if case .read(let command) = frame.kind, let own = readWriteDelayMs[command] { writeDelay = own }
        scheduler.after(writeDelay) { [weak self] in self?.session?.linkWriteFinished(success: true) }
        switch frame.kind {
        case .ownerCheck:
            let identity = Array(frame.bytes[7..<13])
            guard identity == ownerBytes else { reply(0x30, [1]); return }
            if style == .none || challengePassed { reply(0x30, [0]); return }
            let block: [UInt8] = (0..<16).map { UInt8(($0 * 37 + 11) & 255) }
            challenge = block
            reply(0x30, style == .xor ? [0, 0] + block : style == .aesLegacy ? [0] + block : [0, 1] + block)
        case .challengeReply:
            guard let challenge else { reply(0x31, [2]); return }
            let key = OwnerCheckKeys.key(Session.keyIndex)
            let expected = style == .xor ? (0..<16).map { challenge[$0] ^ key[$0] }
                : (try? AES128.encryptECB(key: key, blocks: challenge)) ?? []
            let answer = Array(frame.bytes[5..<(frame.bytes.count - 3)])
            challengePassed = answer == expected
            reply(0x31, [challengePassed ? 0 : 3])
        case .change(let change):
            changes.append(change)
            guard acknowledgesChanges else { return }
            if let refusesChanges, change.cmd != 0x50 { reply(change.cmd, [UInt8(refusesChanges)]); return }
            if security(change) { return }
            reply(change.cmd, [0])
            if appliesChanges { apply(change) }
        case .read(let command):
            guard !silent, let data = replies[command] else { return }
            reply(Int(command.rawValue), data, delayMs: readDelayMs[command])
        case .pinRead:
            pinReads += 1
            guard !silent, let pinReply else { return }
            reply(0x7a, pinReply)
        }
    }

    // MARK: the Security page's frames (tests: the connection double)

    /// The 0x7A reply (status, enabled 0/1, four digits), or nil for no reply.
    public var pinReply: [UInt8]? = [0, 0, 0xff, 0xff, 0xff, 0xff]
    /// PIN reads the session sent.
    public private(set) var pinReads = 0
    /// The release's reply status, or nil: the scooter ends the link instead (dropOnRelease) or stays silent.
    public var releaseStatus: Int? = 0
    /// Called when a release arrives (tests drop the link here, as the UT5 MAX does about 88 ms later).
    public var onRelease: (() -> Void)?

    /// A PIN or release frame, as the scooter keeps them: 0x63 [1, 1, d…] sets and turns the PIN on, [e, 0, …] turns it
    /// on or off; 0x50 answers releaseStatus. Returns false when the frame isn't one of them.
    private func security(_ change: MutationFrame) -> Bool {
        let payload = Array(change.bytes[5..<(change.bytes.count - 3)])
        switch change.cmd {
        case 0x63:
            reply(0x63, [0])
            guard appliesChanges, var pin = pinReply, pin.count == 6 else { return true }
            if payload[1] == 1 { pin[1] = 1; for i in 0..<4 { pin[2 + i] = payload[2 + i] } } else { pin[1] = payload[0] }
            pinReply = pin
            return true
        case 0x50:
            onRelease?()
            if let releaseStatus { reply(0x50, [UInt8(releaseStatus)]) }
            return true
        default:
            return false
        }
    }

    public func close() { closed = true }

    /// Changes the session sent, in order.
    public private(set) var changes: [MutationFrame] = []
    /// A scooter that ignores writes (no acknowledgement), or acknowledges them and keeps its old value.
    public var acknowledgesChanges = true
    public var appliesChanges = true
    /// A scooter that answers every write (but a release) with this error status and applies nothing: a refused change.
    public var refusesChanges: Int?

    /// Applies a write to the status reply: another model's control where its variant reads it (SimulatedModel), else as
    /// a UT5 MAX keeps it, the catalogue control with this opcode and selector.
    private func apply(_ change: MutationFrame) {
        guard var status = replies[.vehicle] else { return }
        if SimulatedModel.apply(&status, change) { replies[.vehicle] = status; return }
        let frame = change.bytes
        let cmd = Int(frame[3]), payload = Array(frame[5..<(frame.count - 3)]).map(Int.init)
        if cmd == 0x6f && payload.count == 5 {
            if payload[0] == 3, status.count >= 32 { for i in 0..<4 { status[28 + i] = UInt8(payload[1 + i]) } }
        } else if let f = ScooterCommands.catalog().first(where: { $0.cmd == cmd && $0.selector == Array(payload.dropLast()) }),
                  status.count > f.payloadOffset + 1, let value = payload.last {
            let old = Int(status[f.payloadOffset + 1])
            let raw = f.zeroIsOff ? value : (old & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask)
            status[f.payloadOffset + 1] = UInt8(raw & 255)
        }
        replies[.vehicle] = status
    }

    /// Sends an unsolicited report (0x90, 0x91, 0x92) as the scooter does while it is on.
    public func push(_ cmd: Int, _ dataWithStatus: [UInt8]) { reply(cmd, dataWithStatus) }

    /// A read's write callback delay, where it differs from writeDelayMs (one slow write among quick ones).
    public var readWriteDelayMs: [ReadCommand: Int64] = [:]

    /// A read's reply delay, where it differs from replyDelayMs (to change the order replies arrive in).
    public var readDelayMs: [ReadCommand: Int64] = [:]

    private func reply(_ cmd: Int, _ data: [UInt8], delayMs: Int64? = nil) {
        let packet = Wire.encode(cmd: cmd, data: data, lengthPresent: true, flag: 0)
        var at = 0
        var delay = delayMs ?? replyDelayMs
        while at < packet.count {
            let chunk = Array(packet[at..<min(packet.count, at + chunkSize)])
            at += chunkSize
            scheduler.after(delay) { [weak self] in
                guard let self, !self.closed else { return }
                self.session?.linkReceived(chunk)
            }
            delay += 1
        }
    }

    /// Plausible UT5 MAX-shaped replies (status byte first), built like the parity kit's fixtures.
    public static func standardReplies(serial: String) -> [ReadCommand: [UInt8]] {
        var status = [UInt8](repeating: 0, count: 44)
        status[2] = 3 // settings byte 1: the mode
        status[3] = 1 // settings byte 2: locked
        status[8] = 1 // metric
        status[32] = 80 // charge limit
        var battery = [UInt8](repeating: 0, count: 37)
        battery[1] = 0; battery[2] = 67
        let millivolts = 52345
        for i in 0..<4 { battery[3 + i] = UInt8((millivolts >> (8 * i)) & 255) }
        let milliamps: UInt32 = 0x8000_04d2
        for i in 0..<4 { battery[7 + i] = UInt8((milliamps >> (8 * UInt32(i))) & 255) }
        battery[11] = 97; battery[12] = 21
        var firmware: [UInt8] = [0]
        for part in ["2046", "1011", "0105", "0001"] { firmware += Array(part.utf8) }
        return [
            .vehicle: status,
            .serial: [0] + Array(serial.utf8),
            .battery: battery,
            .batteryExtra: [0, 0, 1],
            .firmware: firmware,
        ]
    }
}
