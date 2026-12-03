// Every Apple-only call the backup format needs, behind one small internal protocol (BackupPlatform), so a Linux build
// adds one file: PBKDF2-HMAC-SHA256 (CommonCrypto), AES-256-GCM, SHA-256 and MD5 (CryptoKit), and the staging folder's
// file protection and backup exclusion. Nothing else under Backup/ imports an Apple framework.
//
// Linux (CI only, ios/README.md "Linux"): LinuxTestPlatform at the end has no backup encryption: deriving the key throws
// "Backup encryption is unavailable on this device", so an encrypted backup is refused there before any record is read,
// and the tests that need the key skip on Linux (BackupParityTests, BackupContainerTests, replay-check.sh's backup
// steps; the Mac job and the coordinator's Mac check run them). SHA-256 (LinuxTestCrypto.swift's) and MD5 (below, for
// owner files' name-based IDs) are plain Swift. Apple platforms never compile it.
import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// What the backup format asks of the platform. Keys and passwords pass through here only as bytes and are never logged.
protocol BackupPlatform {
    /// PBKDF2 with HMAC-SHA256: `length` bytes from the password's bytes and the salt.
    func pbkdf2SHA256(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) throws -> [UInt8]
    /// AES-GCM with a 128-bit tag appended to the ciphertext, as javax.crypto's "AES/GCM/NoPadding" writes it.
    func sealGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], plain: UnsafeRawBufferPointer) throws -> [UInt8]
    /// The plain bytes, or nil when the tag does not verify (a wrong password or a damaged record).
    func openGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], sealed: [UInt8]) -> [UInt8]?
    func sha256() -> BackupHasher
    func md5(_ bytes: [UInt8]) -> [UInt8]
    /// Keep a private folder out of device backups and iCloud, and protect its files while the phone is locked.
    func protectPrivateFolder(_ url: URL)
    /// Give a file (or folder) moving into the app's live storage the live class: readable after the first unlock.
    func protectLive(_ url: URL) throws
}

/// An incremental SHA-256.
protocol BackupHasher: AnyObject {
    func update(_ bytes: UnsafeRawBufferPointer)
    func finish() -> [UInt8]
}

enum Backup {
    #if canImport(CommonCrypto) && canImport(CryptoKit)
    static var platform: BackupPlatform = ApplePlatform()
    #else
    static var platform: BackupPlatform = LinuxTestPlatform()
    #endif
}

#if canImport(CommonCrypto) && canImport(CryptoKit)
struct ApplePlatform: BackupPlatform {
    func pbkdf2SHA256(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: length)
        let status = password.withUnsafeBytes { p in
            salt.withUnsafeBufferPointer { s in
                out.withUnsafeMutableBufferPointer { o in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                                         s.baseAddress, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                                         o.baseAddress, length)
                }
            }
        }
        guard status == kCCSuccess else { throw BackupError("backup_engine_backup_encryption_unavailable_device") }
        return out
    }
    func sealGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], plain: UnsafeRawBufferPointer) throws -> [UInt8] {
        do {
            let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
            return [UInt8](box.ciphertext) + [UInt8](box.tag)
        } catch { throw BackupError.io("The backup could not be encrypted.") }
    }
    func openGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], sealed: [UInt8]) -> [UInt8]? {
        guard sealed.count >= 16, let n = try? AES.GCM.Nonce(data: nonce),
              let box = try? AES.GCM.SealedBox(nonce: n, ciphertext: sealed[0..<(sealed.count - 16)], tag: sealed[(sealed.count - 16)...]),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad) else { return nil }
        return [UInt8](plain)
    }
    func sha256() -> BackupHasher { SHA256Hasher() }
    func md5(_ bytes: [UInt8]) -> [UInt8] { [UInt8](Insecure.MD5.hash(data: bytes)) }
    func protectPrivateFolder(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
        #if os(iOS)
        // Files created inside inherit the folder's class: readable while open, sealed once the phone locks.
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
        #endif
    }
    func protectLive(_ url: URL) throws {
        #if os(iOS)
        do { try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path) }
        catch { throw BackupError("backup_engine_could_not_prepare_restore") }
        #endif
    }
}

final class SHA256Hasher: BackupHasher {
    private var state = SHA256()
    func update(_ bytes: UnsafeRawBufferPointer) { state.update(bufferPointer: bytes) }
    func finish() -> [UInt8] { [UInt8](state.finalize()) }
}
#endif

#if !(canImport(CommonCrypto) && canImport(CryptoKit))
/// Linux test builds only: hashing in plain Swift, no backup encryption (see the note at the top).
struct LinuxTestPlatform: BackupPlatform {
    func pbkdf2SHA256(password: [UInt8], salt: [UInt8], iterations: Int, length: Int) throws -> [UInt8] {
        throw BackupError("backup_engine_backup_encryption_unavailable_device")
    }
    func sealGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], plain: UnsafeRawBufferPointer) throws -> [UInt8] {
        throw BackupError("backup_engine_backup_encryption_unavailable_device")
    }
    func openGCM(key: [UInt8], nonce: [UInt8], aad: [UInt8], sealed: [UInt8]) -> [UInt8]? { nil }
    func sha256() -> BackupHasher { LinuxTestSHA256Hasher() }
    func md5(_ bytes: [UInt8]) -> [UInt8] { LinuxTestMD5.hash(bytes) }
    func protectPrivateFolder(_ url: URL) {}
    func protectLive(_ url: URL) throws {}
}

final class LinuxTestSHA256Hasher: BackupHasher {
    private var buffer: [UInt8] = []
    func update(_ bytes: UnsafeRawBufferPointer) { buffer.append(contentsOf: bytes) }
    func finish() -> [UInt8] { LinuxTestSHA256.hash(buffer) }
}

/// MD5 (RFC 1321), for UUID.nameUUIDFromBytes only.
enum LinuxTestMD5 {
    private static let s: [UInt32] = [7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
                                      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21]
    private static let k: [UInt32] = (0..<64).map { i in UInt32(truncatingIfNeeded: Int64(abs(sin(Double(i + 1))) * 4294967296.0)) }
    static func hash(_ message: [UInt8]) -> [UInt8] {
        var a0: UInt32 = 0x67452301, b0: UInt32 = 0xefcdab89, c0: UInt32 = 0x98badcfe, d0: UInt32 = 0x10325476
        var data = message
        data.append(0x80)
        while data.count % 64 != 56 { data.append(0) }
        let bits: UInt64 = UInt64(message.count) &* 8
        for i in 0..<8 { data.append(UInt8(truncatingIfNeeded: bits >> UInt64(8 * i))) }
        for chunk in stride(from: 0, to: data.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                for j in 0..<4 {
                    let byte: UInt32 = UInt32(data[chunk + 4 * i + j])
                    m[i] |= byte << UInt32(8 * j)
                }
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                var f: UInt32, g: Int
                switch i {
                case 0..<16: f = (b & c) | (~b & d); g = i
                case 16..<32: f = (d & b) | (~d & c); g = (5 * i + 1) % 16
                case 32..<48: f = b ^ c ^ d; g = (3 * i + 5) % 16
                default: f = c ^ (b | ~d); g = (7 * i) % 16
                }
                f = f &+ a &+ k[i] &+ m[g]
                a = d; d = c; c = b
                let rotated: UInt32 = (f << s[i]) | (f >> (32 - s[i]))
                b = b &+ rotated
            }
            a0 = a0 &+ a; b0 = b0 &+ b; c0 = c0 &+ c; d0 = d0 &+ d
        }
        var out: [UInt8] = []
        for word in [a0, b0, c0, d0] { for j in 0..<4 { out.append(UInt8(truncatingIfNeeded: word >> UInt32(8 * j))) } }
        return out
    }
}
#endif
