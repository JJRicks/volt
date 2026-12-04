// CrashRecord.install on the iPhone: the next crash's note, written as Volt dies, for the next report's diagnostics
// file only. An Objective-C exception (its name) or the signal that ends the process (a Swift trap is SIGTRAP), with
// Volt's own frames as offsets into the app's code, never another library's frames and never a message. The signal
// path writes only with async-signal-safe calls into a buffer prepared at launch; the handler that was there before
// runs afterwards, so the crash itself goes on as usual. No third-party crash reporter.
import Darwin
import Foundation
import MachO
import VoltKit

enum CrashReporter {
    private static var installed = false

    /// Once per process, at launch.
    static func install(file: URL, appVersion: String) {
        guard !installed else { return }
        installed = true
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        CrashSignal.prepare(path: file.path, version: CrashRecord.version(appVersion))
        previousException = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler { exception in
            let addresses = exception.callStackReturnAddresses.map { $0.uintValue }
            let text = CrashRecord.encode(CrashRecord.Crash(name: exception.name.rawValue, addresses: addresses),
                                          appVersion: CrashSignal.versionText, wallMs: Int64(Date().timeIntervalSince1970 * 1000),
                                          own: CrashSignal.ownFrame)
            if CrashRecord.write(URL(fileURLWithPath: CrashSignal.pathText), text) { CrashSignal.written = 1 }
            CrashReporter.previousException?(exception)
        }
        for signal in CrashSignal.signals { CrashSignal.installHandler(signal) }
    }
    nonisolated(unsafe) static var previousException: (@convention(c) (NSException) -> Void)?
}

/// The signal path's state, all set up at launch.
enum CrashSignal {
    static let signals: [Int32] = [SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP]
    nonisolated(unsafe) static var pathText = ""
    nonisolated(unsafe) static var versionText = "unknown"
    nonisolated(unsafe) static var path: UnsafeMutablePointer<CChar>?
    nonisolated(unsafe) static var temp: UnsafeMutablePointer<CChar>?
    nonisolated(unsafe) static var header: [UInt8] = []
    nonisolated(unsafe) static var buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: CrashRecord.MAX_FILE_BYTES)
    nonisolated(unsafe) static var frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)
    /// Volt's code (the main executable's __TEXT segment) and its load address, which offsets count from.
    nonisolated(unsafe) static var textStart: UInt = 0, textEnd: UInt = 0, imageBase: UInt = 0
    /// The handlers that were there before, by signal number (a fixed table: nothing is looked up in a dictionary).
    nonisolated(unsafe) static var previous = UnsafeMutablePointer<sigaction>.allocate(capacity: 64)
    nonisolated(unsafe) static var hadPrevious = UnsafeMutablePointer<Bool>.allocate(capacity: 64)
    nonisolated(unsafe) static var written: sig_atomic_t = 0

    static func prepare(path: String, version: String) {
        pathText = path
        versionText = version
        self.path = strdup(path)
        temp = strdup(path + ".tmp")
        header = Array(version.utf8)
        hadPrevious.initialize(repeating: false, count: 64)
        // Every static the handler reads is made now: Swift sets a global up on its first use (swift_once), which may
        // allocate or lock, so none of that may happen inside the handler. backtrace's own first-call setup too.
        _ = buffer; _ = frames; _ = digits; _ = previous
        cursor = 0; written = 0
        _ = backtrace(frames, 1)
        // Volt's own code: the main executable's __TEXT segment.
        if let image = _dyld_get_image_header(0) {
            var size: UInt = 0
            image.withMemoryRebound(to: mach_header_64.self, capacity: 1) { h in
                if let text = getsegmentdata(h, "__TEXT", &size) { textStart = UInt(bitPattern: text); textEnd = textStart + size }
            }
            imageBase = UInt(bitPattern: image)
        }
    }

    /// "Volt+0x…" for an address in Volt's own code, else nil.
    static func ownFrame(_ address: UInt) -> String? {
        guard textStart != 0, address >= textStart, address < textEnd else { return nil }
        return "Volt+0x" + String(address - imageBase, radix: 16)
    }

    static func installHandler(_ signal: Int32) {
        var action = sigaction()
        action.__sigaction_u.__sa_sigaction = { number, _, _ in CrashSignal.handle(number) }
        action.sa_flags = SA_SIGINFO
        sigemptyset(&action.sa_mask)
        var old = sigaction()
        sigaction(signal, &action, &old)
        guard signal >= 0, signal < 64 else { return }
        previous[Int(signal)] = old
        hadPrevious[Int(signal)] = true
    }

    private static func name(_ signal: Int32) -> StaticString {
        switch signal {
        case SIGABRT: return "SIGABRT"
        case SIGBUS: return "SIGBUS"
        case SIGFPE: return "SIGFPE"
        case SIGILL: return "SIGILL"
        case SIGSEGV: return "SIGSEGV"
        case SIGTRAP: return "SIGTRAP"
        default: return "SIGNAL"
        }
    }

    /// Where the next byte of the note goes (statics only in the signal path: nothing is captured, so nothing allocates).
    nonisolated(unsafe) static var cursor = 0
    nonisolated(unsafe) static var digits = UnsafeMutablePointer<UInt8>.allocate(capacity: 24)

    private static func putByte(_ b: UInt8) { if cursor < CrashRecord.MAX_FILE_BYTES { buffer[cursor] = b; cursor += 1 } }
    private static func put(_ s: StaticString) {
        let p = s.utf8Start
        for i in 0..<s.utf8CodeUnitCount { putByte(p[i]) }
    }
    private static func put(_ v: UInt, radix: UInt) {
        var count = 0, rest = v
        repeat { let x = UInt8(rest % radix); digits[count] = x < 10 ? 48 + x : 87 + x; count += 1; rest /= radix } while rest > 0 && count < 24
        while count > 0 { count -= 1; putByte(digits[count]) }
    }

    /// The crash note, with async-signal-safe calls only: the frames, the clock, open, write, rename.
    static func handle(_ signal: Int32) {
        if written == 0, let path, let temp {
            written = 1
            cursor = 0
            put("volt-crash-v1\nwall=")
            var now = timeval()
            gettimeofday(&now, nil)
            put(UInt(now.tv_sec) * 1000 + UInt(now.tv_usec / 1000), radix: 10)
            put("\nversion=")
            for i in 0..<header.count { putByte(header[i]) }
            put("\nexception="); put(name(signal)); put("\n")
            let count = Int(backtrace(frames, 128))
            var kept = 0, other: UInt = 0
            for i in 0..<count {
                let address = UInt(bitPattern: frames[i])
                if kept < CrashRecord.MAX_FRAMES, textStart != 0, address >= textStart, address < textEnd {
                    put("at=Volt+0x"); put(address - imageBase, radix: 16); put("\n"); kept += 1
                } else { other += 1 }
            }
            put("other="); put(other, radix: 10); put("\n")
            let fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            if fd >= 0 {
                _ = Darwin.write(fd, buffer, cursor)
                close(fd)
                rename(temp, path)
            }
        }
        // The handler that was there before, else the default: the crash goes on.
        if signal >= 0, signal < 64, hadPrevious[Int(signal)] { sigaction(signal, previous + Int(signal), nil) } else { Darwin.signal(signal, SIG_DFL) }
        raise(signal)
    }
}
