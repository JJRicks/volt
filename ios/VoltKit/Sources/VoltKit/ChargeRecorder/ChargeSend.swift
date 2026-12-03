// Port of ChargeSend.java: Email to Volt on Charge history & recordings. What to tell the owner when the export behind it
// is refused, the hand-over (Mailbox) that keeps a finished export, a failure or a prepared attachment for whichever
// screen shows Volt when it is ready, the attachment's name and type (gzip over 25 MB), compressing a large export beside
// itself, and clearing what an interrupted compression left behind. Pure apart from the files it is given.
//
// The iPhone has no activities: a "receiver" is whatever screen can present the email (the share sheet) now, registered
// and unregistered as Android's activity is; "recreating" is a screen rebuilt while the export runs.
import Foundation
import zlib

public enum ChargeSend {
    public enum Refusal: String, CaseIterable, Sendable { case stopRecording = "STOP_RECORDING", chooseScooter = "CHOOSE_SCOOTER", quiet = "QUIET" }

    /// recording: a charge is being recorded now; exporting: an earlier export is still being written.
    public static func refusal(_ recording: Bool, _ exporting: Bool) -> Refusal { recording ? .stopRecording : .quiet }
    /// As above, and noScooter: no scooter is chosen, which is refused too and which the owner can fix.
    public static func refusal(_ noScooter: Bool, _ recording: Bool, _ exporting: Bool) -> Refusal {
        noScooter ? .chooseScooter : refusal(recording, exporting)
    }
    /// The Email to Volt row is enabled only with a scooter chosen and no export being written.
    public static func rowEnabled(_ service: Bool, _ scooterChosen: Bool, _ exporting: Bool) -> Bool { service && scooterChosen && !exporting }

    public enum Outcome: String, CaseIterable, Sendable { case sent = "SENT", exportFailed = "EXPORT_FAILED", noEmailApp = "NO_EMAIL_APP" }
    /// After the export was moved into place and the email offered: attached is false when the attachment couldn't be
    /// prepared, opened whether an app took the email.
    public static func outcome(_ attached: Bool, _ opened: Bool) -> Outcome { !attached ? .exportFailed : opened ? .sent : .noEmailApp }

    /// A temporary file younger than this (either way, for a clock change) is another report's file being made.
    public static let TEMPORARY_KEEP_MS: Int64 = 60_000
    public static func dropTemporary(_ modifiedMs: Int64, _ nowMs: Int64) -> Bool { abs(nowMs - modifiedMs) >= TEMPORARY_KEEP_MS }

    /// A finished export and the model line of the scooter whose recordings it holds, taken at the tap (empty for none).
    public final class Export {
        public let file: URL?
        public let model: String
        /// Nil unless it failed; else the message to show, rendered only when shown (so a language change while it is held
        /// shows it in the language current then). An empty message means the host's own "could not be exported".
        public let failure: (() -> String)?
        /// Nil unless the export was already moved into place as the email's attachment; then its address and snapshot file.
        public let attachment: String?
        public let snapshot: URL?

        public convenience init(_ file: URL?, _ model: String?) { self.init(file, model, nil, nil, nil) }
        private init(_ file: URL?, _ model: String?, _ failure: (() -> String)?, _ attachment: String?, _ snapshot: URL?) {
            self.file = file; self.model = model ?? ""; self.failure = failure; self.attachment = attachment; self.snapshot = snapshot
        }
        /// The export failed with this message (rendered when shown).
        public static func failed(_ message: @escaping () -> String) -> Export { Export(nil, "", message, nil, nil) }
        /// The export failed with this text (nil: empty, the host's own text).
        public static func failed(_ text: String?) -> Export { let t = text ?? ""; return failed { t } }
        /// The export, now the email's attachment at this address (its file: snapshot), still to be emailed.
        public static func attached(_ uri: String, _ snapshot: URL?, _ model: String?) -> Export { Export(nil, model, nil, uri, snapshot) }
        public var failed: Bool { failure != nil }
        public var attached: Bool { attachment != nil }
        /// Drops it unshown: a file (or an attachment's snapshot) is deleted, a failure just goes.
        public func discard() {
            if let file { try? FileManager.default.removeItem(at: file) }
            if let snapshot { try? FileManager.default.removeItem(at: snapshot) }
        }
    }

    /// The screen that presents what arrives; compared by identity, as Android compares its activity's receiver.
    public final class Receiver {
        let accept: (Export) -> Void
        public init(_ accept: @escaping (Export) -> Void) { self.accept = accept }
    }

    /// Where a finished export goes: the screen showing Volt now, whichever asked. With none, it waits until one registers
    /// or for HOLD_MS; once the app has truly closed (not a rebuild) it is deleted instead.
    public final class Mailbox {
        public static let HOLD_MS: Int64 = 2 * 60_000
        /// Java's synchronized methods: one lock, held while a receiver is called (recursive, so a receiver may call back in).
        private let lock = NSRecursiveLock()
        private var receiver: Receiver?
        private var accepting = true
        private var held: Export?
        private var heldAt: Int64 = 0
        public init() {}

        /// The screen's own: it presents what arrives now, and what waited for it if that is recent.
        public func register(_ receiver: Receiver, _ nowMs: Int64) {
            lock.lock(); defer { lock.unlock() }
            self.receiver = receiver; accepting = true
            let waiting = held; held = nil
            guard let waiting else { return }
            if nowMs - heldAt >= 0 && nowMs - heldAt < Self.HOLD_MS { receiver.accept(waiting) } else { waiting.discard() }
        }
        /// The screen is going: a rebuild keeps an export arriving meanwhile for the next one; closing drops it.
        public func unregister(_ receiver: Receiver, _ recreating: Bool) {
            lock.lock(); defer { lock.unlock() }
            if self.receiver !== receiver { return }
            self.receiver = nil; accepting = recreating
            if !recreating, let h = held { h.discard(); held = nil }
        }
        /// A finished export, a failed one or one made the email's attachment: to the screen, else held (one at a time; an
        /// older one is dropped, its file deleted), else dropped.
        public func deliver(_ export: Export?, _ nowMs: Int64) {
            guard let export, export.file != nil || export.failed || export.attached else { return }
            lock.lock(); defer { lock.unlock() }
            if let r = receiver { r.accept(export); return }
            if !accepting { export.discard(); return }
            if let h = held, h !== export, h.file == nil || h.file != export.file { h.discard() }
            held = export; heldAt = nowMs
        }
    }

    /// The recordings' own name (not report diagnostics' volt-diagnostics.json), gzip-compressed over 25 MB.
    public static let NAME = "volt-charge-recordings.json", TYPE = "application/json"
    public static let COMPRESSED_NAME = NAME + ".gz", COMPRESSED_TYPE = "application/gzip"
    public static let COMPRESS_OVER_BYTES: Int64 = 25 * 1000 * 1000

    /// How a recordings file of some size is attached.
    public struct Attachment: Equatable, Sendable {
        public let name: String, type: String
        public let compressed: Bool
    }
    static let PLAIN = Attachment(name: NAME, type: TYPE, compressed: false), COMPRESSED = Attachment(name: COMPRESSED_NAME, type: COMPRESSED_TYPE, compressed: true)
    /// The attachment for a recordings file of this many bytes: compressed only when it is over 25 MB.
    public static func attachment(_ bytes: Int64) -> Attachment { bytes > COMPRESS_OVER_BYTES ? COMPRESSED : PLAIN }
    /// The attachment that carries this name, else nil.
    public static func named(_ name: String?) -> Attachment? { name == NAME ? PLAIN : name == COMPRESSED_NAME ? COMPRESSED : nil }
    private static func size(_ file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
    /// Whether a file is ready to attach as it is: one prepare() compressed (*.gz), or one of 25 MB or less.
    public static func ready(_ file: URL) -> Bool { file.lastPathComponent.hasSuffix(".gz") || !attachment(size(file)).compressed }
    /// The attachment a ready file is sent as: compressed exactly when it is named *.gz.
    public static func of(_ ready: URL) -> Attachment { ready.lastPathComponent.hasSuffix(".gz") ? COMPRESSED : PLAIN }

    public enum SendError: Error { case io(String) }
    /// Makes a finished export ready to attach: a file of 25 MB or less, or one already prepared, is returned as it is; a
    /// larger one is streamed through gzip into "<its name>.gz" beside it (via "<its name>.gz.tmp", synced first), and the
    /// original is then deleted. On failure nothing it made is left, and the original stays for the caller to delete.
    public static func prepare(_ source: URL) throws -> URL {
        if ready(source) { return source }
        let folder = source.deletingLastPathComponent()
        let zipped = folder.appendingPathComponent(source.lastPathComponent + ".gz")
        let temporary = folder.appendingPathComponent(zipped.lastPathComponent + ".tmp")
        let fm = FileManager.default
        do {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: temporary.path, isDirectory: &isDirectory), isDirectory.boolValue { throw SendError.io("temporary file blocked") }
            guard fm.createFile(atPath: temporary.path, contents: nil) else { throw SendError.io("temporary file") }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: temporary)
            do { try gzip(input, output); try output.synchronize(); try output.close() } catch { try? output.close(); throw error }
            if fm.fileExists(atPath: zipped.path) { try fm.removeItem(at: zipped) }
            try fm.moveItem(at: temporary, to: zipped)
        } catch {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: temporary.path, isDirectory: &isDirectory), !isDirectory.boolValue { try? fm.removeItem(at: temporary) }
            try? fm.removeItem(at: zipped)
            throw error
        }
        try? fm.removeItem(at: source)
        return zipped
    }

    /// The leftovers of an interrupted compression, given every name in the exports folder: any "*.tmp", and a "*.json"
    /// with its own "<name>.gz.tmp" or "<name>.gz" beside it. A finished export stays for its one-day window.
    public static func leftover(_ name: String, _ names: Set<String>) -> Bool {
        if name.hasSuffix(".tmp") { return true }
        return name.hasSuffix(".json") && (names.contains(name + ".gz.tmp") || names.contains(name + ".gz"))
    }
    /// Deletes the leftovers in this folder of exports, and returns how many went.
    @discardableResult
    public static func clearLeftovers(_ directory: URL) -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        let names = Set(files.map(\.lastPathComponent))
        var cleared = 0
        for f in files where (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true && leftover(f.lastPathComponent, names) {
            if (try? FileManager.default.removeItem(at: f)) != nil { cleared += 1 }
        }
        return cleared
    }

    /// Streams input to output as gzip (Java's GZIPOutputStream header: no name, no time, OS 0), 64 KB at a time, so a large
    /// export is never held in memory; closes neither. Decompressed, the output is exactly the input's bytes.
    public static func gzip(_ input: FileHandle, _ output: FileHandle) throws {
        try output.write(contentsOf: Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0]))
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                            Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw SendError.io("deflate") }
        defer { deflateEnd(&stream) }
        var crc: uLong = zlib.crc32(0, nil, 0)
        var total: UInt64 = 0
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var finished = false
        while !finished {
            var block = [UInt8](try input.read(upToCount: 64 * 1024) ?? Data())
            let flush = block.isEmpty ? Z_FINISH : Z_NO_FLUSH
            if !block.isEmpty {
                crc = block.withUnsafeBufferPointer { zlib.crc32(crc, $0.baseAddress, uInt($0.count)) }
                total += UInt64(block.count)
            }
            try block.withUnsafeMutableBufferPointer { source in
                stream.next_in = source.baseAddress; stream.avail_in = uInt(source.count)
                repeat {
                    let (status, produced) = chunk.withUnsafeMutableBufferPointer { out -> (Int32, Int) in
                        stream.next_out = out.baseAddress; stream.avail_out = uInt(out.count)
                        let status = zlib.deflate(&stream, flush)
                        return (status, out.count - Int(stream.avail_out))
                    }
                    if status == Z_STREAM_ERROR { throw SendError.io("deflate") }
                    if produced > 0 { try output.write(contentsOf: Data(chunk[0..<produced])) }
                    if status == Z_STREAM_END { finished = true; break }
                } while stream.avail_out == 0 || stream.avail_in > 0
            }
        }
        var trailer = Data()
        for shift in stride(from: 0, to: 32, by: 8) { trailer.append(UInt8(truncatingIfNeeded: UInt32(truncatingIfNeeded: crc) >> UInt32(shift))) }
        for shift in stride(from: 0, to: 32, by: 8) { trailer.append(UInt8(truncatingIfNeeded: UInt32(truncatingIfNeeded: total) >> UInt32(shift))) }
        try output.write(contentsOf: trailer)
    }
}
