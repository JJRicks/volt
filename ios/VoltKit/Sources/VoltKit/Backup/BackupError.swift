// Why reading or writing a backup file was refused, as Android throws it (BackupException.java and the plain IOExceptions
// around it). Android's refusals carry a catalog message (M.backupEngine…, here the same key in the text catalog) and a
// code a screen branches on. A few refusals come from Java's own classes with Java's English (an EOFException with no
// message for a file cut short, a ZipException, the record cipher's "password is incorrect" IOException); those keep
// Java's class name and text so the golden cases compare them exactly.
//
// A message never includes a value from the file: no key, serial, address, password or file contents.
import Foundation

public struct BackupError: Error, Equatable, CustomStringConvertible, Sendable {
    /// BackupException.Code: what a screen does with the refusal.
    public enum Code: String, Sendable { case failed = "FAILED", changed = "CHANGED", noSpace = "NO_SPACE" }

    public let code: Code
    /// The text catalog key (Android's string name) for a BackupException; nil for Java's own exceptions.
    public let key: String?
    /// Java's exception class (BackupException, IOException, EOFException, ZipException, UTFDataFormatException).
    public let javaClass: String
    /// Java's own message for a non-catalog exception (nil where Java has none, as EOFException).
    let javaMessage: String?

    /// A BackupException with a catalog message.
    init(_ key: String, code: Code = .failed) {
        self.key = key; self.code = code; javaClass = "BackupException"; javaMessage = nil
    }
    /// One of Java's own IOExceptions, with Java's English (which Android shows as it is, too).
    init(java javaClass: String, _ message: String?) {
        key = nil; code = .failed; self.javaClass = javaClass; javaMessage = message
    }

    /// The text a screen shows, in the shown language (Java's own exceptions are English on Android as well).
    public var message: String { key.map { TextCatalog.string($0) } ?? javaMessage ?? "" }
    /// Java's getMessage() in English, for golden comparisons and logs ("" where Java's is null).
    public var english: String { key.map { TextCatalog.render($0, language: "en") } ?? javaMessage ?? "" }
    public var description: String { javaClass + ": " + english }

    // Java's own refusals that the format code raises.
    static let eof = BackupError(java: "EOFException", nil)
    /// AppDataArchive.crypt on a failed tag: a wrong password and a damaged record read the same, as on Android.
    static let wrongPasswordOrDamaged = BackupError(java: "IOException", "The password is incorrect or the backup is damaged.")
    static func zip(_ message: String) -> BackupError { BackupError(java: "ZipException", message) }
    static func utf(_ message: String) -> BackupError { BackupError(java: "UTFDataFormatException", message) }
    static func io(_ message: String) -> BackupError { BackupError(java: "IOException", message) }
}
