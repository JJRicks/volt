// The owner check's crypto, ported from Volt's Protocol.java: AES-128-ECB with no padding over whole 16-byte blocks,
// under one of the official app's five fixed keys. Apple platforms use CommonCrypto (CryptoKit has no raw ECB).
#if canImport(CommonCrypto)
import CommonCrypto
#endif

enum OwnerCheckKeys {
    // The official app's constants, as Volt's Protocol.java carries them (including its fourth key).
    private static let keys: [[UInt8]] = [
        "a0a1a2a3a4a5a6a7a8a9aaabacadaeaf",
        "446d10726dbe05f662dfaaf01327303f",
        "a285ccec814fe961742995e8eba92247",
        "3fee80ff96df5cf542eaac93281fe529",
        "4eb4d464d6ef53ed6ce94558de9a5ee3",
    ].map { Hex.bytes($0)! }

    static func key(_ index: Int) -> [UInt8] { keys[index] }
}

public enum AES128 {
    /// AES-128 in ECB mode with no padding. `blocks` must be whole 16-byte blocks.
    public static func encryptECB(key: [UInt8], blocks: [UInt8]) throws -> [UInt8] {
        try require(key.count == 16, "AES-128 needs a 16-byte key")
        try require(!blocks.isEmpty && blocks.count % 16 == 0, "AES input must be whole blocks")
        #if canImport(CommonCrypto)
        var out = [UInt8](repeating: 0, count: blocks.count)
        var moved = 0
        let status = key.withUnsafeBytes { k in
            blocks.withUnsafeBytes { input in
                out.withUnsafeMutableBytes { output in
                    CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                            k.baseAddress, key.count, nil, input.baseAddress, blocks.count,
                            output.baseAddress, output.count, &moved)
                }
            }
        }
        try require(status == CCCryptorStatus(kCCSuccess) && moved == blocks.count, "AES failed")
        return out
        #else
        // Linux CI only (LinuxTestCrypto.swift): the iPhone and Mac never compile this branch.
        return stride(from: 0, to: blocks.count, by: 16).flatMap {
            LinuxTestAES128.encryptBlock(key: key, block: Array(blocks[$0..<($0 + 16)]))
        }
        #endif
    }
}
