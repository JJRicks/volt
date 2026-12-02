// Known-answer tests for the crypto. The AES test runs everywhere: CommonCrypto on Apple platforms, the Linux-only
// stand-in (LinuxTestCrypto.swift) in Linux CI, both held to the standard's answers. The SHA-256 test is Linux only.
import XCTest
@testable import VoltKit

final class LinuxTestCryptoTests: XCTestCase {
    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    func testAESMatchesFIPS197() throws {
        // FIPS 197 appendix C.1 (AES-128).
        let out = try AES128.encryptECB(key: Hex.bytes("000102030405060708090a0b0c0d0e0f")!,
                                        blocks: Hex.bytes("00112233445566778899aabbccddeeff")!)
        XCTAssertEqual(hex(out), "69c4e0d86a7b0430d8cdb78070b4c55a")
        // SP 800-38A F.1.1 (ECB-AES128), all four blocks.
        let ecb = try AES128.encryptECB(key: Hex.bytes("2b7e151628aed2a6abf7158809cf4f3c")!, blocks: Hex.bytes(
            "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710")!)
        XCTAssertEqual(hex(ecb),
            "3ad77bb40d7a3660a89ecaf32466ef97f5d3d58503b9699de785895a96fdbaaf43b1cd7f598ece23881b00e3ed0306887b0c785e27e8ad3f8223207104725dd4")
    }

    #if !canImport(CommonCrypto)
    // Linux only: Apple platforms use CommonCrypto's SHA-256 and never compile the stand-in.
    func testSHA256MatchesFIPS180() {
        let cases: [(String, String)] = [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
             "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
            (String(repeating: "a", count: 1000), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3"),
        ]
        for (input, expected) in cases { XCTAssertEqual(hex(LinuxTestSHA256.hash(Array(input.utf8))), expected, input) }
    }
    #endif
}
