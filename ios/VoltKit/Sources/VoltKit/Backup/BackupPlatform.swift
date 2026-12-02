// Every Apple-only call the backup format needs, behind one small internal protocol (BackupPlatform), so a Linux build
// adds one file: PBKDF2-HMAC-SHA256 (CommonCrypto), AES-256-GCM, SHA-256 and MD5 (CryptoKit), and the staging folder's
// file protection and backup exclusion. Nothing else under Backup/ imports an Apple framework.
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
}

/// An incremental SHA-256.
protocol BackupHasher: AnyObject {
    func update(_ bytes: UnsafeRawBufferPointer)
    func finish() -> [UInt8]
}

enum Backup {
    static var platform: BackupPlatform = ApplePlatform()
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
}

final class SHA256Hasher: BackupHasher {
    private var state = SHA256()
    func update(_ bytes: UnsafeRawBufferPointer) { state.update(bufferPointer: bytes) }
    func finish() -> [UInt8] { [UInt8](state.finalize()) }
}
#endif
