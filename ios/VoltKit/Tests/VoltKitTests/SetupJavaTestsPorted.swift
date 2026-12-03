// The Java tests of setup and security, ported case for case where they test the rules (OwnerIdentityParserTest,
// KeyRouteTest, NewOwnerKeyTest, MadeKeyPromptTest, NewKeyRouteTest's gate, FindNearbyTest, ProximityFollowUpTest,
// OwnerReleaseTest's outcomes, OwnerReleaseDropTest, ReleaseHoldsTest, AdvertisedIdentityTest's manufacturer data).
// Their source checks (BleController, MoreScreen, OnboardingScreen wiring) read Android's screens and are the screens'
// pull request's to mirror. Also: no type here puts a key in an error, a description or a debug description.
import XCTest
@testable import VoltKit

final class SetupJavaTestsPorted: XCTestCase {
    static let ID = "860012345678"

    // MARK: OwnerIdentityParserTest

    private func equal(_ id: String, _ role: Int, _ input: String, file: StaticString = #filePath, line: UInt = #line) {
        do {
            let r = try OwnerIdentityParser.parse(input)
            XCTAssertEqual(r.identity, id, file: file, line: line)
            XCTAssertEqual(r.role, role, file: file, line: line)
        } catch {
            XCTFail("refused: \(error)", file: file, line: line)
        }
    }

    private func rejects(_ input: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try OwnerIdentityParser.parse(input), file: file, line: line)
    }

    /// OwnerIdentityParserTest.row: a logcat line with the frame's bytes in brackets.
    static func row(_ bytes: [UInt8]) -> String {
        "1791800000.123 123 456 D com.navee.ucaret: Send authData: [" + bytes.map { JavaChars.hex([$0], upper: false) }.joined(separator: " ") + "]"
    }

    static func auth(_ hex: String, _ key: Int, _ role: Int, encrypted: Bool = false) -> [UInt8] {
        try! Wire.auth(identity: Hex.bytes(hex)!, keyIndex: key, role: role, encrypted: encrypted)
    }

    func testParserExplicitBackups() {
        let id = Self.ID
        equal(id, 0, "  " + id + "\n")
        equal("AB12CD34EF56", 0, "ab12cd34ef56")
        equal(id, 0, "{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"" + id + "\",\"role\":0,\"model_name\":\"NAVEE UT5 MAX\"}")
        equal(id, 1, "{\"owner_identity\":\"" + id + "\",\"role\":1}")
        equal(id, 1, "Owner identity: " + id + "\r\nShared-user option: ON\r\n")
        equal(id, 0, "Keep this private.\nOwner identity: " + id + "\nShared-user option: OFF\n")
        equal(id, 1, "{ \"identity\" : \"" + id + "\", \"role\" : \"1\" }")
        equal(id, 0, "owner_identity: " + id + "\nOwner identity: " + id + "\n")
        equal("886B33AF01C2", 0, "88 6B 33 AF 01 C2")
        equal("886B33AF01C2", 0, "88:6b:33:af:01:c2")
        equal("886B33AF01C2", 0, "88-6B-33-AF-01-C2")
        equal("886B33AF01C2", 0, "  88 6b 33 Af 01 c2 \n")
        equal(id, 0, "86 00 12 34 56 78")
        // The popup's two rows of three bytes.
        equal("886B33AF01C2", 0, "88 6B 33\nAF 01 C2")
        equal("886B33AF01C2", 0, "88 6B 33\r\nAF 01 C2")
        equal("886B33AF01C2", 0, "88 6b 33\naf 01 c2\n")
        equal("886B33AF01C2", 0, "\r\n  88 6B 33\r\nAF 01 C2\r\n")
        equal(id, 0, "86 00 12\n34 56 78")
        for bad in ["88 6B 33\n\nAF 01 C2", "88 6B 33\r\n\r\nAF 01 C2", "88 6B 33\n\r\nAF 01 C2", "88 6B 33\rAF 01 C2", "88 6B 33\n\rAF 01 C2",
                    "88 6B 33 \nAF 01 C2", "88 6B 33\n AF 01 C2", "88 6B\n33 AF 01 C2", "88 6B 33 AF\n01 C2", "88\n6B\n33\nAF\n01\nC2",
                    "88 6B 33\nAF 01 C2\n88 6B 33\nAF 01 C2", "88:6B:33\nAF:01:C2", "88-6B-33\r\nAF-01-C2", "88 6B 33\nAF:01:C2",
                    "88 6B 33\nAF 01-C2", "88 6B 33\tAF 01 C2", "88 6B 33\u{2028}AF 01 C2", "88 6B 33\u{85}AF 01 C2", "Key:\n88 6B 33\nAF 01 C2",
                    "88 6B 33\nAF 01", "88 6B 33\nAF 01 C2 D4", "88 6B 3\nAF 01 C2", "886B33\nAF01C2"] {
            rejects(bad)
        }
    }

    func testParserCaptureFrames() {
        let id = Self.ID
        for key in 0...4 {
            equal(id, 0, Self.row(Self.auth(id, key, 0)))
            equal(id, 1, Self.row(Self.auth(id, key, 1)))
        }
        let valid = Self.row(Self.auth(id, 3, 0))
        equal(id, 0, "D unrelated: Authorization: do not import this\n" + valid + "\n" + valid)
        equal(id, 0, valid + " trailing explanation not part of the bracketed frame")
        equal(id, 0, "Send authData: " + JavaChars.hex(Self.auth(id, 1, 0), upper: false))
        equal(id, 0, "Send authData: [" + JavaChars.hex(Self.auth(id, 1, 0), upper: true) + "]")
        var damaged = Self.auth(id, 1, 0)
        damaged[14] ^= 1
        equal(id, 0, Self.row(damaged) + "\n" + valid)
    }

    func testParserInvalidOrAmbiguousInputs() {
        let id = Self.ID
        var bad: [String?] = [nil, "", "\n   ", "1234", "1234567890XYZ", "owner_identity: 1234567890123", "{\"owner_identity\":\"123456789012345\"}"]
        let field: String = "{\"owner_identity\":\"" + id + "\",\"role\":"
        for role in ["2}", "10}", "-1}", "1.5}", "true}", "0,\"role\":1}"] { bad.append(field + role) }
        bad.append("Owner identity: " + id + "\nrole:1\nShared-user option: OFF")
        bad.append("owner_identity: " + id + "\nowner_identity: 860087654321\n")
        let first: String = Self.row(Self.auth(id, 0, 0))
        bad.append(first + "\n" + Self.row(Self.auth("860087654321", 0, 0)))
        bad.append(first + "\n" + Self.row(Self.auth(id, 0, 1)))
        bad.append("Send otherData: [" + JavaChars.hex(Self.auth(id, 0, 0), upper: false) + "]")
        bad.append("Authorization: " + id)
        bad.append("owner_identity: " + id + "garbage")
        bad.append("unrelated_identity: " + id)
        for input in bad { rejects(input) }
        let frame = Self.auth(id, 0, 0)
        for offset in [0, 1, 2, 3, 4, 5, 6, 13, 14, 15, 16] {
            var damaged = frame
            damaged[offset] ^= 0x40
            if offset < 14 {
                var sum = 0
                for i in 0..<14 { sum += Int(damaged[i]) }
                damaged[14] = UInt8(sum & 255)
            }
            rejects(Self.row(damaged))
        }
        rejects(Self.row(Self.auth(id, 0, 0, encrypted: true)))
        rejects("Send authData: [55 aa 00 30 09 00 00 86 00 12 34 56 78 00 00 fe fd]")
        let hex = JavaChars.hex(frame, upper: false)
        rejects("Send authData: " + hex + " arbitrary suffix")
        rejects("Send authData: [" + String(hex.dropFirst(2)) + "]")
        rejects("Send authData: [" + hex + " 00]")
        rejects(String(repeating: "x", count: 1_048_577))
        // A file of blank lines up to the limit after a field: Java's answer (role 0), read in one pass on the iPhone
        // (Java's own ^\s* scan is quadratic there).
        equal(id, 0, "owner_identity: " + id + "\n" + String(repeating: "\n", count: 1_048_000))
        equal(id, 1, "owner_identity: " + id + String(repeating: "\n", count: 1_000_000) + "Shared-user option: ON")
        for bad in ["88 6B 33 AF 01", "88 6B 33 AF 01 C2 D4", "88 6B 33 AF 01 C", "88 6B 33-AF 01 C2", "88:6B:33 AF:01:C2", "88 6B 33 AF 01-C2",
                    "88  6B 33 AF 01 C2", "88 6B 33 AF 01 C2 x", "x 88 6B 33 AF 01 C2", "Key: 88 6B 33 AF 01 C2", "88_6B_33_AF_01_C2",
                    "88.6B.33.AF.01.C2", "88\t6B\t33\tAF\t01\tC2", "88 6B 33 AF 01 CG", "886 B33 AF0 1C2 ab cd",
                    "88 6B 33 AF 01 C2\n88 6B 33 AF 01 C2", "\u{FF18}\u{FF18} 6B 33 AF 01 C2", "8 86B 33 AF 01 C2", "886B 33AF 01C2"] {
            rejects(bad)
        }
    }

    // MARK: keys never leak

    /// Every refusal's text, and every description of the setup types, holds none of the cases' keys, as hex (either case,
    /// with or without separators) or as raw bytes.
    func testNoKeyInAnyErrorOrDescription() throws {
        let keys = ["886B33AF01C2", "860012345678", "880000000000", "88FFFFFFFFFF", NewOwnerKey.generate(rest: [1, 2, 3, 4, 5])]
        func leaks(_ text: String) -> String? {
            let upper = text.uppercased()
            for k in keys {
                let pairs = stride(from: 0, to: 12, by: 2).map { String(Array(k)[$0..<$0 + 2]) }
                for sep in ["", " ", ":", "-"] where upper.contains(pairs.joined(separator: sep)) { return k }
                // Raw bytes: the key's bytes as characters.
                let raw = String(decoding: Hex.bytes(k)!, as: UTF8.self)
                if text.contains(raw) { return k }
            }
            return nil
        }
        var texts: [String] = []
        var inputs: [String?] = []
        for k in keys {
            let one: String = MadeKeyPrompt.oneRow(k)
            let frames: String = Self.row(Self.auth(k, 0, 0)) + "\n" + Self.row(Self.auth(k, 0, 1))
            inputs.append(k)
            inputs.append(one)
            inputs.append(MadeKeyPrompt.twoRows(k))
            inputs.append("owner_identity: " + k + "\nrole: 2")
            inputs.append("owner_identity: " + k + "\nowner_identity: 860087654321")
            inputs.append("88 " + one)
            inputs.append(k + "x")
            inputs.append("key " + k)
            inputs.append(frames)
        }
        for input in inputs {
            do {
                let r = try OwnerIdentityParser.parse(input)
                texts += [String(describing: r), String(reflecting: r), "\(r)"]
            } catch {
                texts += [String(describing: error), String(reflecting: error), error.localizedDescription, "\(error)"]
            }
        }
        for refusal in PinRules.Refusal.allCases { texts += [String(describing: refusal), String(reflecting: refusal)] }
        let pin = try PinRules.parsePin(try Wire.parse([0x55, 0xaa, 0, 0x7a, 6, 0, 1, 1, 2, 3, 4, 0x5d, 0xfe, 0xfd].fixedChecksum()), ownerAuthenticated: true)
        texts += [String(describing: pin), String(reflecting: pin)]
        XCTAssertFalse(String(describing: pin).contains("1234"), "a PIN's digits are never described")
        for k in keys {
            texts += [String(describing: NewOwnerKey.offer(k, savedMac: nil, address: "AA"))]
            let find = FindNearby.findOutcome(savedMac: "AA", savedSerial: "S", picked: "BB", savedElsewhere: false, confirmed: true,
                                              ownerCheck: .passed, serialReply: [0] + Array("S".utf8), statusRead: true, otherSaved: false)
            texts += [String(describing: find), String(reflecting: find)]
        }
        let recheck = ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnect: true, profileId: "p1",
                                                  serial: "N25380000US123456", request: SetupParityTests.request, target: 1, ack: true,
                                                  sentMs: 0, nowMs: 0, completion: nil)!
        texts += [String(describing: recheck), String(reflecting: recheck)]
        let holds = ReleaseHolds(savedHeld: ["p1"], savedOwed: ["p1"], store: nil)
        texts += [String(describing: holds), String(reflecting: holds)]
        XCTAssertGreaterThan(texts.count, 100)
        for text in texts { XCTAssertNil(leaks(text), "a key in: \(text)") }
        // And the setup sources build no key into a message: the refusals are cases, not text.
        XCTAssertEqual(OwnerIdentityParser.Refusal.allCases.map(\.description),
                       ["EMPTY_OR_TOO_LARGE", "NEED_HEX", "NO_IDENTITY", "UNSUPPORTED_ROLE", "CONFLICTING"])
    }

    // MARK: KeyRouteTest

    func testKeyRouteWordsAndFiles() {
        let ownerKey = "88A1B2C3D4E5", mac = "C0:FF:EE:00:00:01", serial = "Q2538ZZ9US7777777", profileName = "My blue scooter"
        for route in KeyRoute.ROUTES {
            XCTAssertEqual(KeyRoute.known(route), route)
            XCTAssertEqual(KeyRoute.kept(route), route, "a route word has the saved shape")
        }
        XCTAssertEqual(Set(KeyRoute.ROUTES).count, KeyRoute.ROUTES.count)
        for other in [nil, "", "Typed", "typed ", "made;1", serial, mac, ownerKey, profileName, "a_newer_route"] as [String?] {
            XCTAssertEqual(KeyRoute.known(other), KeyRoute.UNKNOWN)
        }
        XCTAssertTrue(KeyRoute.saved(KeyRoute.UNKNOWN).isEmpty && KeyRoute.saved(nil).isEmpty && KeyRoute.saved(profileName).isEmpty)
        XCTAssertEqual(KeyRoute.saved(KeyRoute.TYPED), KeyRoute.TYPED)
        XCTAssertEqual(KeyRoute.kept("a_newer_route"), "a_newer_route")
        for other in [nil, "", "Typed", profileName, mac, ownerKey, serial.lowercased() + "x_long_enough_to_pass_32_chars"] as [String?] {
            XCTAssertTrue(KeyRoute.kept(other).isEmpty)
        }
        let browser = "{\n  \"format\": \"navee-offline-owner-v1\",\n  \"owner_identity\": \"" + ownerKey + "\",\n  \"role\": 0,\n"
            + "  \"model_name\": \"NAVEE scooter\",\n  \"captured_at_utc\": \"2026-11-01T10:00:00.000Z\",\n  \"note\": \"Private\"\n}\n"
        let computer = browser.replacingOccurrences(of: "NAVEE scooter", with: "NAVEE UT5 MAX").replacingOccurrences(of: ".000Z", with: "Z")
        for helperFile in [browser, computer] {
            XCTAssertEqual(KeyRoute.ofFile(KeyRoute.CHROME_USB, helperFile), KeyRoute.CHROME_USB)
            XCTAssertEqual(KeyRoute.ofFile(KeyRoute.DESKTOP_HELPER, helperFile), KeyRoute.DESKTOP_HELPER)
            XCTAssertEqual(KeyRoute.ofFile(nil, helperFile), KeyRoute.HELPER_FILE)
            XCTAssertEqual(KeyRoute.ofFile(KeyRoute.SHIZUKU, helperFile), KeyRoute.HELPER_FILE)
            XCTAssertEqual(KeyRoute.ofIdentityInput(helperFile), KeyRoute.HELPER_FILE)
        }
        let backup = "{\n  \"format\": \"navee-offline-owner-v1\",\n  \"name\": \"" + profileName + "\",\n  \"owner_identity\": \"" + ownerKey
            + "\",\n  \"role\": 0,\n  \"scooter_address\": \"" + mac + "\",\n  \"scooter_serial\": \"" + serial + "\"\n}"
        let capture = "11-01 10:00:00.000 D NaveeBle: Send authData: [55 aa 00 30 09 00 00 88 a1 b2 c3 d4 e5 00 00 fe fd]"
        let handMade = "{\"owner_identity\": \"" + ownerKey + "\", \"role\": 1, \"captured_at_utc\": \"2026-11-01T10:00:00Z\"}"
        for other in [backup, ownerKey, capture, handMade, "", nil] as [String?] {
            for helper in [KeyRoute.CHROME_USB, KeyRoute.DESKTOP_HELPER, nil] as [String?] {
                XCTAssertEqual(KeyRoute.ofFile(helper, other), KeyRoute.SETUP_FILE)
            }
        }
        func spaced(_ sep: String) -> String { stride(from: 0, to: 12, by: 2).map { String(Array(ownerKey)[$0..<$0 + 2]) }.joined(separator: sep) }
        for typed in [ownerKey, ownerKey.lowercased(), spaced(" "), spaced(":"), spaced("-"), " " + ownerKey + "\n"] {
            XCTAssertEqual(KeyRoute.ofIdentityInput(typed), KeyRoute.TYPED)
        }
        for other in [backup, capture, handMade, "", nil] as [String?] { XCTAssertEqual(KeyRoute.ofIdentityInput(other), KeyRoute.SETUP_FILE) }
    }

    final class Store: NewOwnerKey.Records {
        var map: [String: String] = [:]
        func get(_ key: String) -> String? { map[key] }
        func write(_ key: String, _ value: String?) throws -> Bool { map[key] = value; return true }
    }

    func testMadeKeyLife() {
        let mac = "C0:FF:EE:00:00:01", other = "C0:FF:EE:00:00:02", profile = "f0000000-0000-4000-8000-00000000000f"
        let store = Store(), key = NewOwnerKey.key(profile)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), false), KeyRoute.MADE_NO_RECORD)
        XCTAssertTrue(NewOwnerKey.recordNew(store, profileId: profile))
        for saved in [KeyRoute.MADE, ""] { XCTAssertEqual(KeyRoute.reported(saved, store.get(key)), KeyRoute.MADE) }
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), false), KeyRoute.MADE_NOT_OFFERED)
        XCTAssertEqual(NewOwnerKey.offerTo(store, profileId: profile, savedMac: "", address: mac), .SEND)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), false), KeyRoute.MADE_TIED)
        XCTAssertTrue(NewOwnerKey.refusedBy(store, profileId: profile, address: mac))
        XCTAssertEqual(store.get(key), NewOwnerKey.OFFERED)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), false), KeyRoute.MADE_REFUSED)
        XCTAssertEqual(KeyRoute.madeKey("", store.get(key), false), KeyRoute.MADE_REFUSED)
        XCTAssertEqual(NewOwnerKey.offerTo(store, profileId: profile, savedMac: "", address: other), .SEND)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), false), KeyRoute.MADE_TIED)
        XCTAssertEqual(KeyRoute.madeKey(KeyRoute.MADE, store.get(key), true), KeyRoute.MADE_ACCEPTED)
        for route in KeyRoute.ROUTES where route != KeyRoute.MADE {
            XCTAssertEqual(KeyRoute.madeKey(route, nil, true), KeyRoute.MADE_NONE)
            XCTAssertEqual(KeyRoute.reported(route, nil), route)
        }
    }

    // MARK: NewOwnerKeyTest

    func testNewKeyShapeAndRandomness() {
        func shaped(_ key: String?) -> Bool {
            guard let key, key.utf16.count == 12, key.hasPrefix("88") else { return false }
            return key.unicodeScalars.allSatisfy { ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "F") }
        }
        var system = SystemRandomNumberGenerator()
        var seen = Set<String>()
        for _ in 0..<500 {
            let key = NewOwnerKey.generate(using: &system)
            XCTAssertTrue(shaped(key), key.isEmpty ? "empty" : "shaped")
            seen.insert(key)
            XCTAssertTrue(shaped(NewOwnerKey.generate()))
        }
        XCTAssertEqual(seen.count, 500, "500 keys from the system's secure source all differ")
        for position in stride(from: 2, to: 12, by: 2) {
            let values = Set(seen.map { String(Array($0)[position..<position + 2]) })
            XCTAssertGreaterThan(values.count, 100, "byte at \(position / 2) varies")
        }
        XCTAssertEqual(NewOwnerKey.generate(rest: [0, 0, 0, 0, 0]), "880000000000")
        XCTAssertEqual(NewOwnerKey.generate(rest: [255, 255, 255, 255, 255]), "88FFFFFFFFFF")
        XCTAssertFalse(shaped(nil) || shaped("860012345678") || shaped("88001234567") || shaped("88001234567G"))
        // Accepted everywhere a key is: the parser reads it back as an owner, the owner check carries it as bytes 7-12.
        for _ in 0..<50 {
            let key = NewOwnerKey.generate(using: &system)
            let parsed = try? OwnerIdentityParser.parse(key)
            XCTAssertEqual(parsed?.identity, key)
            XCTAssertEqual(parsed?.role, 0)
            let frame = Self.auth(key, 1, 0)
            XCTAssertEqual(frame.count, 17)
            XCTAssertEqual(frame[3], 0x30)
            XCTAssertEqual(JavaChars.hex(Array(frame[7..<13]), upper: true), key)
            XCTAssertEqual(frame[6], 0)
        }
    }

    func testNewKeyRemovalRecordAndOffers() {
        let a = "C0:FF:EE:00:00:0A", b = "C0:FF:EE:00:00:0B", c = "C0:FF:EE:00:00:0C"
        let made = NewOwnerKey.MADE, offered = NewOwnerKey.OFFERED
        XCTAssertTrue(NewOwnerKey.removable(offered: false, accepted: false))
        XCTAssertFalse(NewOwnerKey.removable(offered: true, accepted: false))
        XCTAssertFalse(NewOwnerKey.removable(offered: true, accepted: true))
        XCTAssertFalse(NewOwnerKey.removable(offered: false, accepted: true))
        XCTAssertEqual(NewOwnerKey.key("p-1"), NewOwnerKey.PREFIX + "p-1")
        XCTAssertFalse(NewOwnerKey.offered(nil))
        XCTAssertFalse(NewOwnerKey.offered(made))
        XCTAssertTrue(NewOwnerKey.offered(offered) && NewOwnerKey.offered(a))
        XCTAssertTrue(NewOwnerKey.tie(nil).isEmpty && NewOwnerKey.tie(made).isEmpty && NewOwnerKey.tie(offered).isEmpty)
        XCTAssertEqual(NewOwnerKey.tie(a), a)
        XCTAssertEqual(NewOwnerKey.offer(nil, savedMac: "", address: a), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(made, savedMac: "", address: a), .TIE)
        XCTAssertEqual(NewOwnerKey.offer(made, savedMac: nil, address: a), .TIE)
        XCTAssertEqual(NewOwnerKey.offer(offered, savedMac: "", address: c), .TIE)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: "", address: a), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: "", address: a.lowercased()), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: "", address: b), .ELSEWHERE)
        XCTAssertEqual(NewOwnerKey.offer(made, savedMac: "", address: ""), .ELSEWHERE)
        XCTAssertEqual(NewOwnerKey.offer(made, savedMac: "", address: nil), .ELSEWHERE)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: "", address: ""), .ELSEWHERE)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: a, address: "C0:FF:EE:00:00:AA"), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(a, savedMac: a, address: a), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(offered, savedMac: a, address: b), .SEND)
        XCTAssertEqual(NewOwnerKey.offer(made, savedMac: a, address: b), .SEND)
        XCTAssertEqual(NewOwnerKey.afterRefusal(a, address: a), offered)
        XCTAssertEqual(NewOwnerKey.afterRefusal(a, address: a.lowercased()), offered)
        XCTAssertEqual(NewOwnerKey.afterRefusal(a, address: b), a)
        XCTAssertEqual(NewOwnerKey.afterRefusal(made, address: a), made)
        XCTAssertEqual(NewOwnerKey.afterRefusal(offered, address: a), offered)
        XCTAssertNil(NewOwnerKey.afterRefusal(nil, address: a))
        XCTAssertEqual(NewOwnerKey.merged(a, made), a)
        XCTAssertEqual(NewOwnerKey.merged(a, nil), a)
        XCTAssertEqual(NewOwnerKey.merged(a, b), a)
        XCTAssertEqual(NewOwnerKey.merged(made, a), a)
        XCTAssertEqual(NewOwnerKey.merged(nil, a), a)
        XCTAssertEqual(NewOwnerKey.merged(offered, a), a)
        XCTAssertEqual(NewOwnerKey.merged(a, offered), a)
        XCTAssertEqual(NewOwnerKey.merged(offered, made), offered)
        XCTAssertEqual(NewOwnerKey.merged(made, offered), offered)
        XCTAssertEqual(NewOwnerKey.merged(made, nil), made)
        XCTAssertEqual(NewOwnerKey.merged(nil, made), made)
        XCTAssertNil(NewOwnerKey.merged(nil, nil))
    }

    /// SharedPreferences as Android behaves: memory changes on every write, the disk only when the write succeeds.
    final class Prefs: NewOwnerKey.Records {
        var memory: [String: String] = [:], disk: [String: String] = [:]
        var written: [String?] = []
        var fail = false, throwing = false
        struct Full: Error {}
        func get(_ key: String) -> String? { memory[key] }
        func write(_ key: String, _ value: String?) throws -> Bool {
            written.append(value)
            memory[key] = value
            if fail && throwing { throw Full() }
            if fail { return false }
            disk[key] = value
            return true
        }
        func seed(_ key: String, _ value: String) { memory[key] = value; disk[key] = value }
    }

    func testRecordWritesNeverSendOnATieOnlyMemoryHolds() {
        let a = "C0:FF:EE:00:00:0A", b = "C0:FF:EE:00:00:0B", p = "f0000000-0000-4000-8000-00000000000f", k = NewOwnerKey.key(p)
        let full = Prefs()
        full.seed(k, NewOwnerKey.MADE)
        full.fail = true
        XCTAssertEqual(NewOwnerKey.offerTo(full, profileId: p, savedMac: "", address: a), .UNSAVED)
        XCTAssertEqual(full.memory[k], NewOwnerKey.MADE)
        XCTAssertEqual(full.disk[k], NewOwnerKey.MADE)
        XCTAssertEqual(NewOwnerKey.offerTo(full, profileId: p, savedMac: "", address: a), .UNSAVED)
        XCTAssertEqual(NewOwnerKey.offerTo(full, profileId: p, savedMac: "", address: b), .UNSAVED)
        XCTAssertEqual(full.written, [a, NewOwnerKey.MADE, a, NewOwnerKey.MADE, b, NewOwnerKey.MADE])
        full.fail = false
        XCTAssertEqual(NewOwnerKey.offerTo(full, profileId: p, savedMac: "", address: a), .SEND)
        XCTAssertEqual(full.disk[k], a)
        let throwing = Prefs()
        throwing.seed(k, NewOwnerKey.MADE)
        throwing.fail = true
        throwing.throwing = true
        XCTAssertEqual(NewOwnerKey.offerTo(throwing, profileId: p, savedMac: "", address: a), .UNSAVED)
        XCTAssertEqual(throwing.memory[k], NewOwnerKey.MADE)
        XCTAssertEqual(NewOwnerKey.offerTo(throwing, profileId: p, savedMac: "", address: a), .UNSAVED)
        let refusal = Prefs()
        refusal.seed(k, a)
        refusal.fail = true
        XCTAssertFalse(NewOwnerKey.refusedBy(refusal, profileId: p, address: a))
        XCTAssertEqual(refusal.memory[k], a)
        XCTAssertEqual(refusal.disk[k], a)
        XCTAssertEqual(NewOwnerKey.offerTo(refusal, profileId: p, savedMac: "", address: b), .ELSEWHERE)
        refusal.fail = false
        XCTAssertTrue(NewOwnerKey.refusedBy(refusal, profileId: p, address: a))
        XCTAssertEqual(refusal.disk[k], NewOwnerKey.OFFERED)
        let other = Prefs()
        other.seed(k, a)
        other.fail = true
        XCTAssertTrue(NewOwnerKey.refusedBy(other, profileId: p, address: b))
        XCTAssertTrue(other.written.isEmpty)
        let fresh = Prefs()
        fresh.fail = true
        XCTAssertFalse(NewOwnerKey.recordNew(fresh, profileId: p))
        XCTAssertNil(fresh.memory[k])
        XCTAssertNil(fresh.disk[k])
        XCTAssertEqual(fresh.written, [NewOwnerKey.MADE, nil], "the restore removes, never writes a value that wasn't there")
        fresh.fail = false
        XCTAssertTrue(NewOwnerKey.recordNew(fresh, profileId: p))
        XCTAssertEqual(fresh.disk[k], NewOwnerKey.MADE)
        let typed = Prefs()
        typed.fail = true
        XCTAssertEqual(NewOwnerKey.offerTo(typed, profileId: p, savedMac: "", address: a), .SEND)
        XCTAssertEqual(NewOwnerKey.offerTo(typed, profileId: p, savedMac: "", address: b), .SEND)
        XCTAssertTrue(typed.written.isEmpty)
        let saved = Prefs()
        saved.seed(k, a)
        saved.fail = true
        XCTAssertEqual(NewOwnerKey.offerTo(saved, profileId: p, savedMac: a, address: b), .SEND)
        XCTAssertTrue(saved.written.isEmpty)
        XCTAssertEqual(saved.memory[k], a)
    }

    /// The council's lockout chains: a made key's record through owner checks and refusals, as the connection drives it.
    func testLockoutChains() {
        let a = "C0:FF:EE:00:00:0A", b = "C0:FF:EE:00:00:0B", c = "C0:FF:EE:00:00:0C", p = "f0000000-0000-4000-8000-00000000000f"
        final class Link {
            let prefs = Prefs(), p: String
            var saved = "", sent = 0
            init(_ record: String?, _ p: String) { self.p = p; if let record { prefs.seed(NewOwnerKey.key(p), record) } }
            var record: String? { prefs.memory[NewOwnerKey.key(p)] }
            func offer(_ address: String) -> Bool {
                guard NewOwnerKey.offerTo(prefs, profileId: p, savedMac: saved, address: address) == .SEND else { return false }
                XCTAssertEqual(prefs.memory[NewOwnerKey.key(p)], prefs.disk[NewOwnerKey.key(p)], "sent only on a record the disk holds")
                sent += 1
                return true
            }
            func refused(_ address: String) { _ = NewOwnerKey.refusedBy(prefs, profileId: p, address: address) }
            var removable: Bool { NewOwnerKey.removable(offered: NewOwnerKey.offered(record), accepted: !saved.isEmpty) }
        }
        let link = Link(NewOwnerKey.MADE, p)
        XCTAssertTrue(link.offer(a) && link.record == a && !link.removable)
        XCTAssertTrue(link.offer(a) && !link.removable)
        XCTAssertTrue(!link.offer(b) && link.record == a && !link.removable, "a second scooter is never offered the key")
        link.refused(b)
        XCTAssertTrue(link.record == a && !link.offer(b) && !link.removable)
        link.refused(a)
        XCTAssertTrue(link.record == NewOwnerKey.OFFERED && !link.removable)
        XCTAssertTrue(link.offer(c) && link.record == c && !link.removable && !link.offer(a))
        link.saved = c
        XCTAssertTrue(link.offer("C0:FF:EE:00:00:CD") && link.record == c && !link.removable)
        let full = Link(NewOwnerKey.MADE, p)
        full.prefs.fail = true
        XCTAssertTrue(!full.offer(a) && full.record == NewOwnerKey.MADE && full.sent == 0 && full.removable)
        XCTAssertTrue(!full.offer(a) && full.sent == 0 && full.removable)
        full.prefs.fail = false
        XCTAssertTrue(full.offer(a) && full.sent == 1 && !full.removable)
        XCTAssertTrue(Link(NewOwnerKey.MADE, p).removable)
        let typed = Link(nil, p)
        XCTAssertTrue(typed.offer(a) && typed.offer(b) && typed.record == nil)
    }

    func testNewKeyGate() {
        // NewKeyRouteTest.gate: Continue needs the store ready and the tick.
        XCTAssertTrue(NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: true))
        XCTAssertFalse(NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: false))
        XCTAssertFalse(NewKeyGate.continueEnabled(storeReady: false, notInNaveeTicked: true))
        XCTAssertFalse(NewKeyGate.continueEnabled(storeReady: false, notInNaveeTicked: false))
    }

    // MARK: MadeKeyPromptTest

    func testMadeKeyPrompt() throws {
        let id = "c0000000-0000-4000-8000-00000000000c", key = "886B33AF01C2", mac = "C0:FF:EE:00:00:01"
        XCTAssertTrue(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: mac, shownFor: ""))
        XCTAssertTrue(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: mac, shownFor: nil))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: false, profileId: id, identity: key, savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: "", shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: nil, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: "", identity: key, savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: nil, identity: key, savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: nil, savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: "886B33AF01", savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: "886B33AF01ZZ", savedMac: mac, shownFor: ""))
        XCTAssertFalse(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: mac, shownFor: id), "dismissed: never again")
        XCTAssertTrue(MadeKeyPrompt.due(madeHere: true, profileId: id, identity: key, savedMac: mac, shownFor: "profile-0"))
        XCTAssertEqual(MadeKeyPrompt.SHOWN, "made_key_shown")
        XCTAssertEqual(MadeKeyPrompt.WAIT_SECONDS, 10)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 0), 10)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: -5000), 10)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 1), 10)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 1000), 9)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 9000), 1)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 9999), 1)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: 10000), 0)
        XCTAssertEqual(MadeKeyPrompt.secondsLeft(elapsedMs: .max), 0)
        for ms in stride(from: Int64(0), to: 10000, by: 250) { XCTAssertFalse(MadeKeyPrompt.doneEnabled(elapsedMs: ms, backupSaved: false)) }
        XCTAssertTrue(MadeKeyPrompt.doneEnabled(elapsedMs: 10000, backupSaved: false))
        XCTAssertTrue(MadeKeyPrompt.doneEnabled(elapsedMs: 0, backupSaved: true))
        XCTAssertTrue(MadeKeyPrompt.doneEnabled(elapsedMs: 4000, backupSaved: true))
        XCTAssertFalse(MadeKeyPrompt.doneEnabled(elapsedMs: 4000, backupSaved: false))
        XCTAssertEqual(MadeKeyPrompt.oneRow(key), "88 6B 33 AF 01 C2")
        XCTAssertEqual(MadeKeyPrompt.oneRow("886b33af01c2"), "88 6B 33 AF 01 C2")
        XCTAssertEqual(MadeKeyPrompt.twoRows(key).split(separator: "\n"), ["88 6B 33", "AF 01 C2"])
        XCTAssertEqual(MadeKeyPrompt.firstRow(key), "88 6B 33")
        XCTAssertEqual(MadeKeyPrompt.spoken(key), "8 8, 6 B, 3 3, A F, 0 1, C 2")
        XCTAssertEqual(MadeKeyPrompt.oneRow("000000000000"), "00 00 00 00 00 00")
        XCTAssertEqual(MadeKeyPrompt.spoken("880000FF0A00"), "8 8, 0 0, 0 0, F F, 0 A, 0 0")
        for bad in [nil, "", "886B33AF01", "886B33AF01C2D4", "886B33AF01GG", "88 6B 33 AF", "\u{FF18}\u{FF18}6B33AF01C2"] as [String?] {
            XCTAssertTrue(MadeKeyPrompt.oneRow(bad).isEmpty && MadeKeyPrompt.twoRows(bad).isEmpty && MadeKeyPrompt.firstRow(bad).isEmpty
                          && MadeKeyPrompt.spoken(bad).isEmpty)
        }
        // What the rider wrote down reads back through the parser as an owner key.
        var system = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let made = NewOwnerKey.generate(using: &system), one = MadeKeyPrompt.oneRow(made), two = MadeKeyPrompt.twoRows(made)
            for text in [two, two.replacingOccurrences(of: "\n", with: "\r\n"), two + "\n", one, one.replacingOccurrences(of: " ", with: ":"),
                         one.replacingOccurrences(of: " ", with: "-"), one.lowercased()] {
                let parsed = try OwnerIdentityParser.parse(text)
                XCTAssertEqual(parsed.identity, made)
                XCTAssertEqual(parsed.role, 0)
            }
        }
        // Go to Home.
        XCTAssertTrue(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: id, shownFor: nil, dismissedHere: false))
        XCTAssertTrue(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: id, shownFor: "", dismissedHere: false))
        XCTAssertTrue(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: id, shownFor: "profile-0", dismissedHere: false))
        XCTAssertFalse(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: id, shownFor: id, dismissedHere: false))
        XCTAssertFalse(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: id, shownFor: nil, dismissedHere: true))
        XCTAssertFalse(MadeKeyPrompt.mayBeOwed(newKeyRoute: false, generatedId: id, shownFor: nil, dismissedHere: false))
        XCTAssertFalse(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: "", shownFor: nil, dismissedHere: false))
        XCTAssertFalse(MadeKeyPrompt.mayBeOwed(newKeyRoute: true, generatedId: nil, shownFor: nil, dismissedHere: false))
        for ms: Int64 in [-5000, 0, 1, 1000, MadeKeyPrompt.HOME_WAIT_MS - 1] {
            XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: true, waitedMs: ms), .wait)
        }
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: true, waitedMs: MadeKeyPrompt.HOME_WAIT_MS), .owed)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: true, waitedMs: .max), .owed)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: false, waitedMs: .max), .now)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: false, waitedMs: 0), .now)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: true, due: true, mayBeOwed: true, waitedMs: 0), .afterPrompt)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: true, due: true, mayBeOwed: true, waitedMs: .max), .afterPrompt)
        XCTAssertEqual(MadeKeyPrompt.home(profileLoaded: true, due: false, mayBeOwed: true, waitedMs: 0), .now)
        // A slow bind: the popup is left to Home and shown there once the profile loads.
        var owedOnHome: String?
        for waited in stride(from: Int64(0), through: 4500, by: 250) {
            let now = MadeKeyPrompt.home(profileLoaded: false, due: false, mayBeOwed: true, waitedMs: waited)
            if now == .wait { continue }
            XCTAssertEqual(waited, MadeKeyPrompt.HOME_WAIT_MS)
            XCTAssertEqual(now, .owed)
            owedOnHome = id
            break
        }
        XCTAssertEqual(owedOnHome, id)
        XCTAssertTrue(MadeKeyPrompt.dueOnHome(owedFor: owedOnHome, profileId: id, madeKey: true, identity: key, savedMac: mac))
        XCTAssertFalse(MadeKeyPrompt.owedStale(profileExists: true, madeKey: true))
        XCTAssertFalse(MadeKeyPrompt.dueOnHome(owedFor: nil, profileId: id, madeKey: true, identity: key, savedMac: mac))
        XCTAssertFalse(MadeKeyPrompt.dueOnHome(owedFor: "profile-0", profileId: id, madeKey: true, identity: key, savedMac: mac))
        XCTAssertFalse(MadeKeyPrompt.dueOnHome(owedFor: id, profileId: id, madeKey: false, identity: key, savedMac: mac))
        XCTAssertFalse(MadeKeyPrompt.dueOnHome(owedFor: id, profileId: id, madeKey: true, identity: key, savedMac: ""))
        XCTAssertFalse(MadeKeyPrompt.dueOnHome(owedFor: id, profileId: id, madeKey: true, identity: "not a key", savedMac: mac))
        XCTAssertTrue(MadeKeyPrompt.owedStale(profileExists: false, madeKey: true) && MadeKeyPrompt.owedStale(profileExists: true, madeKey: false))
    }

    // MARK: FindNearbyTest

    static let saved = "C0:FF:EE:00:00:01", other = "C0:FF:EE:00:00:09", serial = "Q2538ZZ9US7777777"

    func testFindEligibilityPicksSerialsAndScanner() {
        let (saved, other, serial) = (Self.saved, Self.other, Self.serial)
        XCTAssertTrue(FindNearby.eligible(savedMac: saved, savedSerial: serial))
        for s in ["", nil] as [String?] {
            XCTAssertFalse(FindNearby.eligible(savedMac: saved, savedSerial: s))
            XCTAssertFalse(FindNearby.offerRow(savedMac: saved, savedSerial: s))
            XCTAssertFalse(FindNearby.offerHome(savedMac: saved, savedSerial: s, wanted: true, stuck: true, connected: false, simulating: false,
                                                recording: false, pending: false))
            for confirmed in [false, true] {
                XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: s, picked: other, savedElsewhere: false, confirmed: confirmed), .REFUSE)
                XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: s, picked: saved, savedElsewhere: false, confirmed: confirmed), .REFUSE)
            }
        }
        for m in ["", nil] as [String?] {
            XCTAssertFalse(FindNearby.eligible(savedMac: m, savedSerial: serial))
            XCTAssertEqual(FindNearby.pick(savedMac: m, savedSerial: serial, picked: other, savedElsewhere: false, confirmed: true), .REFUSE)
        }
        func home(_ w: Bool, _ s: Bool, _ c: Bool, _ sim: Bool, _ r: Bool, _ p: Bool) -> Bool {
            FindNearby.offerHome(savedMac: saved, savedSerial: serial, wanted: w, stuck: s, connected: c, simulating: sim, recording: r, pending: p)
        }
        XCTAssertTrue(home(true, true, false, false, false, false))
        XCTAssertFalse(home(false, true, false, false, false, false))
        XCTAssertFalse(home(true, false, false, false, false, false))
        XCTAssertFalse(home(true, true, true, false, false, false))
        XCTAssertFalse(home(true, true, false, true, false, false))
        XCTAssertFalse(home(true, true, false, false, true, false))
        XCTAssertFalse(home(true, true, false, false, false, true))
        for confirmed in [false, true] {
            XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: other, savedElsewhere: true, confirmed: confirmed), .REFUSE)
        }
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: other, savedElsewhere: false, confirmed: false), .ASK)
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: other, savedElsewhere: false, confirmed: true), .FIND)
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: saved, savedElsewhere: false, confirmed: false), .CONNECT)
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: saved.lowercased(), savedElsewhere: false, confirmed: false), .CONNECT)
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: "", savedElsewhere: false, confirmed: true), .REFUSE)
        XCTAssertEqual(FindNearby.pick(savedMac: saved, savedSerial: serial, picked: nil, savedElsewhere: false, confirmed: true), .REFUSE)
        XCTAssertEqual(FindNearby.serial(saved: serial, received: serial), .MATCH)
        XCTAssertEqual(FindNearby.serial(saved: serial, received: "Q2538ZZ9US7777778"), .MISMATCH)
        XCTAssertEqual(FindNearby.serial(saved: serial, received: serial.lowercased()), .MISMATCH)
        XCTAssertEqual(FindNearby.serial(saved: serial, received: ""), .MISMATCH)
        XCTAssertEqual(FindNearby.serial(saved: serial, received: nil), .MISMATCH)
        XCTAssertEqual(FindNearby.serial(saved: "", received: serial), .NO_SAVED_SERIAL)
        XCTAssertEqual(FindNearby.serial(saved: nil, received: serial), .NO_SAVED_SERIAL)
        XCTAssertTrue(FindNearby.ordinaryConnect(savedMac: "", picked: other) && FindNearby.ordinaryConnect(savedMac: nil, picked: other))
        XCTAssertTrue(FindNearby.ordinaryConnect(savedMac: saved, picked: saved) && FindNearby.ordinaryConnect(savedMac: saved, picked: saved.lowercased()))
        XCTAssertFalse(FindNearby.ordinaryConnect(savedMac: saved, picked: other) || FindNearby.ordinaryConnect(savedMac: saved, picked: nil)
                       || FindNearby.ordinaryConnect(savedMac: saved, picked: ""))
        XCTAssertFalse(FindNearby.mayConnect(savedMac: saved, picked: other, confirmedFind: "") || FindNearby.mayConnect(savedMac: saved, picked: other, confirmedFind: nil)
                       || FindNearby.mayConnect(savedMac: saved, picked: other, confirmedFind: saved))
        XCTAssertTrue(FindNearby.mayConnect(savedMac: saved, picked: other, confirmedFind: other))
        XCTAssertTrue(!FindNearby.mayConnect(savedMac: saved, picked: "", confirmedFind: "") && FindNearby.mayConnect(savedMac: saved, picked: saved, confirmedFind: ""))
        XCTAssertTrue(FindNearby.serialUnreadable(error: 1, dataLength: 18) && FindNearby.serialUnreadable(error: 0x10, dataLength: 1))
        XCTAssertTrue(FindNearby.serialUnreadable(error: 0, dataLength: 1) && FindNearby.serialUnreadable(error: 0, dataLength: 0))
        XCTAssertTrue(!FindNearby.serialUnreadable(error: 0, dataLength: 18) && !FindNearby.serialUnreadable(error: 0, dataLength: 40))
        for length in 2..<18 { XCTAssertTrue(FindNearby.serialUnreadable(error: 0, dataLength: length)) }
    }

    func testFindTimeoutsAndHomeStay() {
        let (saved, other) = (Self.saved, Self.other)
        var t = FindNearby.Timeouts()
        t.attempt("a")
        t.failed("a", attemptMac: saved, savedMac: saved, reason: .CONNECT_TIMEOUT, neverConnected: false)
        XCTAssertTrue(t.count("a") == 1 && !t.stuck("a"))
        t.failed("a", attemptMac: saved.lowercased(), savedMac: saved, reason: .CONNECT_FAILED, neverConnected: false)
        XCTAssertTrue(t.count("a") == 2 && t.stuck("a"))
        XCTAssertTrue(!t.stuck("b") && t.count("b") == 0)
        for r in [FindNearby.Reason.NATIVE_DISCONNECT, .other] {
            var u = FindNearby.Timeouts()
            u.attempt("a")
            u.failed("a", attemptMac: saved, savedMac: saved, reason: .CONNECT_TIMEOUT, neverConnected: false)
            u.failed("a", attemptMac: saved, savedMac: saved, reason: r, neverConnected: false)
            XCTAssertEqual(u.count("a"), 1)
        }
        for r in FindNearby.Reason.allCases {
            let counted = r == .CONNECT_TIMEOUT || r == .CONNECT_FAILED
            XCTAssertEqual(FindNearby.counts(r, neverConnected: false), counted)
            XCTAssertEqual(FindNearby.counts(r, neverConnected: true), counted || r == .NATIVE_DISCONNECT)
        }
        var early = FindNearby.Timeouts()
        early.attempt("a")
        early.failed("a", attemptMac: saved, savedMac: saved, reason: .NATIVE_DISCONNECT, neverConnected: true)
        early.failed("a", attemptMac: saved, savedMac: saved, reason: .NATIVE_DISCONNECT, neverConnected: true)
        XCTAssertTrue(early.stuck("a"))
        early.connected()
        early.failed("a", attemptMac: saved, savedMac: saved, reason: .NATIVE_DISCONNECT, neverConnected: false)
        XCTAssertEqual(early.count("a"), 0)
        early.failed("a", attemptMac: other, savedMac: saved, reason: .NATIVE_DISCONNECT, neverConnected: true)
        XCTAssertEqual(early.count("a"), 0)
        var o = FindNearby.Timeouts()
        o.attempt("a")
        o.failed("a", attemptMac: other, savedMac: saved, reason: .CONNECT_TIMEOUT, neverConnected: false)
        o.failed("a", attemptMac: other, savedMac: saved, reason: .CONNECT_TIMEOUT, neverConnected: false)
        XCTAssertEqual(o.count("a"), 0)
        o.failed("a", attemptMac: saved, savedMac: "", reason: .CONNECT_TIMEOUT, neverConnected: false)
        o.failed("a", attemptMac: nil, savedMac: saved, reason: .CONNECT_TIMEOUT, neverConnected: false)
        XCTAssertEqual(o.count("a"), 0)
        func fail(_ t: inout FindNearby.Timeouts, _ id: String, _ reason: FindNearby.Reason = .CONNECT_TIMEOUT) {
            t.failed(id, attemptMac: saved, savedMac: saved, reason: reason, neverConnected: false)
        }
        t.connected()
        XCTAssertTrue(t.count("a") == 0 && !t.stuck("a"))
        fail(&t, "a"); fail(&t, "a")
        XCTAssertTrue(t.stuck("a"))
        t.active("a")
        XCTAssertTrue(t.stuck("a"))
        t.active("b")
        XCTAssertTrue(!t.stuck("a") && t.count("b") == 0)
        t.active("a")
        XCTAssertFalse(t.stuck("a"))
        fail(&t, "a"); fail(&t, "a")
        t.attempt("b")
        XCTAssertTrue(!t.stuck("a") && t.count("b") == 0)
        t.attempt("b"); fail(&t, "b")
        t.attempt("b")
        XCTAssertEqual(t.count("b"), 1)
        fail(&t, "c")
        XCTAssertTrue(t.count("c") == 1 && t.count("b") == 0)
        XCTAssertEqual(FindNearby.TIMEOUTS, 2)
        // The Home stay.
        var h = FindNearby.Timeouts()
        h.home(true)
        h.attempt("a"); fail(&h, "a")
        XCTAssertTrue(h.homeCount("a") == 1 && !h.stuckOnHome("a"))
        h.attempt("a"); fail(&h, "a")
        XCTAssertTrue(h.stuckOnHome("a") && h.stuck("a"))
        h.home(true)
        XCTAssertTrue(h.stuckOnHome("a"))
        h.home(false)
        XCTAssertTrue(!h.stuckOnHome("a") && h.homeCount("a") == 0)
        h.attempt("a"); fail(&h, "a"); h.attempt("a"); fail(&h, "a")
        XCTAssertTrue(!h.stuckOnHome("a") && h.count("a") == 4)
        h.home(true)
        XCTAssertTrue(!h.stuckOnHome("a") && h.homeCount("a") == 0)
        h.attempt("a"); fail(&h, "a")
        h.home(false); h.home(true)
        XCTAssertEqual(h.homeCount("a"), 0)
        h.attempt("a"); fail(&h, "a"); h.attempt("a"); fail(&h, "a")
        XCTAssertTrue(h.stuckOnHome("a"))
        var before = FindNearby.Timeouts()
        before.attempt("a")
        before.home(true)
        fail(&before, "a")
        XCTAssertEqual(before.homeCount("a"), 0)
        before.attempt("a"); fail(&before, "a"); before.attempt("a"); fail(&before, "a")
        XCTAssertTrue(before.stuckOnHome("a"))
        var away = FindNearby.Timeouts()
        away.home(true)
        away.attempt("a"); away.home(false); away.home(true)
        fail(&away, "a")
        XCTAssertEqual(away.homeCount("a"), 0)
        var once = FindNearby.Timeouts()
        once.home(true)
        once.attempt("a")
        once.failed("a", attemptMac: saved, savedMac: saved, reason: .NATIVE_DISCONNECT, neverConnected: true)
        fail(&once, "a")
        XCTAssertTrue(once.homeCount("a") == 1 && !once.stuckOnHome("a"), "two reports of one attempt count once on Home")
        var never = FindNearby.Timeouts()
        for _ in 0..<5 { never.attempt("a"); fail(&never, "a") }
        XCTAssertTrue(never.stuck("a") && !never.stuckOnHome("a"))
    }

    func testFindSheet() {
        func heard(_ mac: String, _ rssi: Int, _ pid: String?, _ elsewhere: Bool = false) -> FindNearby.Heard {
            FindNearby.Heard(mac: mac, rssi: rssi, pid: pid, savedElsewhere: elsewhere)
        }
        var list: [FindNearby.Heard?] = [heard("AA:00:00:00:00:01", -80, "25381"), heard("AA:00:00:00:00:02", -55, "25382"),
                                         heard("AA:00:00:00:00:03", -40, "25461"), heard("AA:00:00:00:00:04", -70, nil),
                                         heard("AA:00:00:00:00:05", -60, "25381", true)]
        var s = FindNearby.sheet(list, savedMac: "AA:00:00:00:00:09", family: "2538")
        XCTAssertEqual(s.hidden, 1)
        XCTAssertEqual(s.shown.map { $0.mac!.suffix(2) }, ["02", "05", "04", "01"])
        XCTAssertNil(s.preselected)
        XCTAssertTrue(s.shown[1].savedElsewhere)
        list.append(heard("aa:00:00:00:00:09", -90, "9999"))
        s = FindNearby.sheet(list, savedMac: "AA:00:00:00:00:09", family: "2538")
        XCTAssertTrue(s.preselected == "aa:00:00:00:00:09" && s.shown.count == 5 && s.hidden == 1)
        s = FindNearby.sheet(list, savedMac: "AA:00:00:00:00:09", family: "")
        XCTAssertTrue(s.hidden == 0 && s.shown.count == 6)
        XCTAssertTrue(FindNearby.sameModel(family: FindNearby.family("25381"), pid: "25382") && !FindNearby.sameModel(family: "2538", pid: "25461")
                      && FindNearby.sameModel(family: "2538", pid: nil))
        XCTAssertTrue(FindNearby.sheet([], savedMac: Self.saved, family: "2538").shown.isEmpty)
        XCTAssertTrue(FindNearby.modelId("25461", marker: -1) == nil && FindNearby.modelId("25461", marker: 0) == "25461")
        let f = FindNearby.sheet([heard("AA:00:00:00:00:07", -50, FindNearby.modelId("25461", marker: -1))], savedMac: Self.saved, family: "2538")
        XCTAssertTrue(f.hidden == 0 && f.shown.count == 1)
        XCTAssertEqual([-40, -60, -61, -70, -71, -80, -81].map(FindNearby.signalRank), [4, 4, 3, 3, 2, 2, 1])
        s = FindNearby.sheet([heard("AA:00:00:00:00:01", -66, nil), heard("AA:00:00:00:00:02", -62, nil), heard("AA:00:00:00:00:03", -85, nil)],
                             savedMac: Self.saved, family: "")
        XCTAssertEqual(s.shown.map { $0.mac!.suffix(2) }, ["01", "02", "03"], "equal buckets keep first-heard order")
        s = FindNearby.sheet([heard("AA:00:00:00:00:01", -66, nil), heard("AA:00:00:00:00:02", -62, nil), heard("AA:00:00:00:00:03", -45, nil)],
                             savedMac: Self.saved, family: "")
        XCTAssertEqual(s.shown.map { $0.mac!.suffix(2) }, ["03", "01", "02"], "a bucket change reorders")
    }

    /// A find saves the new address in exactly one case; every other outcome saves nothing and says which.
    func testFindSavesOnlyAfterTheSerialMatches() {
        let serialReply = [UInt8(0)] + Array(Self.serial.utf8)
        func find(_ picked: String?, confirmed: Bool, owner: FindNearby.OwnerCheck, reply: [UInt8]?, elsewhere: Bool = false) -> FindNearby.Find {
            FindNearby.findOutcome(savedMac: Self.saved, savedSerial: Self.serial, picked: picked, savedElsewhere: elsewhere, confirmed: confirmed,
                                   ownerCheck: owner, serialReply: reply, statusRead: true, otherSaved: false)
        }
        let ok = find(Self.other, confirmed: true, owner: .passed, reply: serialReply)
        XCTAssertTrue(ok.savesAddress && ok.outcome == .MATCH && ok.sendsKey)
        XCTAssertFalse(find(Self.other, confirmed: false, owner: .passed, reply: serialReply).sendsKey, "no confirmation: nothing sent")
        XCTAssertFalse(find(Self.other, confirmed: true, owner: .passed, reply: serialReply, elsewhere: true).sendsKey, "another profile's scooter")
        XCTAssertEqual(find(Self.other, confirmed: true, owner: .refused, reply: serialReply).outcome, .OWNER_REFUSED)
        XCTAssertEqual(find(Self.other, confirmed: true, owner: .passedLinkEnded, reply: nil).outcome, .UNCHECKED)
        XCTAssertEqual(find(Self.other, confirmed: true, owner: .passed, reply: [1] + Array(Self.serial.utf8)).outcome, .UNCHECKED)
        XCTAssertEqual(find(Self.other, confirmed: true, owner: .passed, reply: Array(serialReply.prefix(17))).outcome, .UNCHECKED)
        XCTAssertEqual(find(Self.other, confirmed: true, owner: .passed, reply: [0] + Array("Q2538ZZ9US7777778".utf8)).outcome, .MISMATCH)
        XCTAssertFalse(find(Self.saved, confirmed: false, owner: .passed, reply: serialReply).savesAddress, "the saved address: nothing new")
        for outcome in [find(Self.other, confirmed: true, owner: .refused, reply: serialReply),
                        find(Self.other, confirmed: true, owner: .passed, reply: [0] + Array("Q2538ZZ9US7777778".utf8))] {
            XCTAssertFalse(outcome.savesAddress)
        }
    }

    // MARK: ProximityFollowUpTest

    func testProximityRechecks() {
        let scooter = "profile-a", serial = "Q2538ZZ9US7777777"
        func drop(_ target: Int, ack: Bool, at: Int64) -> ProximityFollowUp.Recheck? {
            ProximityFollowUp.afterDrop(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnect: true, profileId: scooter, serial: serial,
                                        request: SetupParityTests.request, target: target, ack: ack, sentMs: at - 300, nowMs: at,
                                        completion: { _ in })
        }
        let r = drop(1, ack: true, at: 10_000)!
        XCTAssertTrue(r.target == 1 && r.ack && r.completion != nil)
        XCTAssertEqual(ProximityFollowUp.closedResult(key: ProximityFollowUp.KEY, sent: true, guided: false, reconnecting: true, nativeDrop: true),
                       .reconnectingNative)
        XCTAssertEqual(ProximityFollowUp.dropNotice(text: "Connection lost", pending: true, key: ProximityFollowUp.KEY, sent: true, guided: false,
                                                    reconnecting: true, nativeDrop: true, retrying: true).form, .native)
        XCTAssertEqual(ProximityFollowUp.sectionNote(owner: true, ready: false, proximity: nil, paired: false, rechecking: true, pairingEnded: false),
                       .reconnecting)
        var v = r.judge(profileId: scooter, serial: serial, read: 1, nowMs: 14_000)
        XCTAssertTrue(v == .CONFIRMED && r.success(v) && r.outcome(v) == .READBACK_SAME)
        XCTAssertEqual(r.notice(v), .confirmed(on: true))
        v = r.judge(profileId: scooter, serial: serial, read: 0, nowMs: 14_000)
        XCTAssertTrue(v == .NOT_CONFIRMED && !r.success(v) && r.outcome(v) == .READBACK_OTHER)
        XCTAssertEqual(r.result(v, read: 0), .readsOther(value: 0))
        XCTAssertEqual(r.notice(v), .notConfirmed)
        v = r.judge(profileId: scooter, serial: serial, read: nil, nowMs: 14_000)
        XCTAssertTrue(v == .UNREADABLE && r.outcome(v) == nil && !r.success(v))
        XCTAssertTrue(!r.expired(nowMs: 10_000 + ProximityFollowUp.RECHECK_WINDOW_MS) && r.expired(nowMs: 10_001 + ProximityFollowUp.RECHECK_WINDOW_MS))
        v = r.judge(profileId: scooter, serial: serial, read: 1, nowMs: 10_001 + ProximityFollowUp.RECHECK_WINDOW_MS)
        XCTAssertTrue(v == .EXPIRED && !r.success(v) && r.outcome(v) == nil && r.result(v, read: nil) == .didNotReconnectInTime && r.notice(v) != nil)
        XCTAssertEqual(r.judge(profileId: scooter, serial: serial, read: 1, nowMs: 9_000), .EXPIRED, "a clock that went backwards")
        v = r.judge(profileId: "profile-b", serial: "Q2418ZZ9ES8888888", read: 1, nowMs: 12_000)
        XCTAssertTrue(v == .OTHER_SCOOTER && !r.success(v) && r.outcome(v) == nil && r.result(v, read: 1) == nil && r.notice(v) == nil)
        XCTAssertEqual(r.judge(profileId: scooter, serial: "Q2418ZZ9ES8888888", read: 1, nowMs: 12_000), .OTHER_SCOOTER)
        XCTAssertEqual(r.judge(profileId: nil, serial: serial, read: 1, nowMs: 12_000), .OTHER_SCOOTER)
        let off = drop(0, ack: true, at: 0)!
        XCTAssertEqual(off.judge(profileId: scooter, serial: serial, read: 0, nowMs: 3000), .CONFIRMED)
        XCTAssertEqual(off.notice(.CONFIRMED), .confirmed(on: false))
        XCTAssertTrue(r.result(.ABANDONED, read: nil) == .disconnectedBeforeCheck && r.notice(.ABANDONED) == nil && !r.success(.ABANDONED))
        let unacked = drop(1, ack: false, at: 5_000)!
        XCTAssertFalse(unacked.ack)
        XCTAssertEqual(unacked.judge(profileId: scooter, serial: serial, read: 1, nowMs: 7_000), .CONFIRMED)
        XCTAssertEqual(unacked.judge(profileId: scooter, serial: serial, read: 0, nowMs: 7_000), .NOT_CONFIRMED)
        let req = SetupParityTests.request
        XCTAssertNil(ProximityFollowUp.afterDrop(key: "proximity_key", sent: false, guided: false, reconnect: true, profileId: scooter, serial: serial,
                                                 request: req, target: 1, ack: false, sentMs: 0, nowMs: 1000, completion: nil))
        XCTAssertNil(ProximityFollowUp.afterDrop(key: "cruise_control", sent: true, guided: false, reconnect: true, profileId: scooter, serial: serial,
                                                 request: req, target: 1, ack: true, sentMs: 0, nowMs: 1000, completion: nil))
        XCTAssertNil(ProximityFollowUp.afterDrop(key: "proximity_key", sent: true, guided: true, reconnect: true, profileId: scooter, serial: serial,
                                                 request: req, target: 1, ack: true, sentMs: 0, nowMs: 1000, completion: nil))
        XCTAssertNil(ProximityFollowUp.afterDrop(key: "proximity_key", sent: true, guided: false, reconnect: false, profileId: scooter, serial: serial,
                                                 request: req, target: 1, ack: true, sentMs: 0, nowMs: 1000, completion: nil))
        XCTAssertNil(ProximityFollowUp.afterDrop(key: "proximity_key", sent: true, guided: false, reconnect: true, profileId: "", serial: serial,
                                                 request: req, target: 1, ack: true, sentMs: 0, nowMs: 1000, completion: nil))
    }

    func testProximityRowsAndWording() {
        XCTAssertEqual(ProximityFollowUp.sectionNote(owner: true, ready: true, proximity: 1, paired: false, rechecking: false, pairingEnded: false), .notPaired)
        XCTAssertNil(ProximityFollowUp.sectionNote(owner: true, ready: true, proximity: 1, paired: true, rechecking: false, pairingEnded: false))
        XCTAssertNil(ProximityFollowUp.sectionNote(owner: true, ready: true, proximity: 0, paired: false, rechecking: false, pairingEnded: false))
        XCTAssertNil(ProximityFollowUp.sectionNote(owner: true, ready: false, proximity: 1, paired: false, rechecking: false, pairingEnded: false))
        XCTAssertNil(ProximityFollowUp.sectionNote(owner: false, ready: true, proximity: 1, paired: false, rechecking: false, pairingEnded: false))
        XCTAssertNil(ProximityFollowUp.sectionNote(owner: true, ready: true, proximity: nil, paired: false, rechecking: false, pairingEnded: false))
        XCTAssertTrue(ProximityFollowUp.pairEnabled(owner: true, busy: false, paired: false, pinOn: false, proximity: 1))
        XCTAssertTrue(ProximityFollowUp.pairEnabled(owner: true, busy: false, paired: false, pinOn: true, proximity: 0))
        XCTAssertFalse(ProximityFollowUp.pairEnabled(owner: true, busy: false, paired: false, pinOn: false, proximity: 0))
        XCTAssertFalse(ProximityFollowUp.pairEnabled(owner: true, busy: false, paired: true, pinOn: true, proximity: 1))
        XCTAssertFalse(ProximityFollowUp.pairEnabled(owner: true, busy: true, paired: false, pinOn: true, proximity: 1))
        XCTAssertFalse(ProximityFollowUp.pairEnabled(owner: false, busy: false, paired: false, pinOn: true, proximity: 1))
        for paired in [false, true] {
            for pin in [false, true] { XCTAssertTrue(ProximityFollowUp.switchEnabled(owner: true, busy: false, proximity: 1, paired: paired, pinOn: pin)) }
        }
        XCTAssertFalse(ProximityFollowUp.switchEnabled(owner: true, busy: false, proximity: 0, paired: false, pinOn: true))
        XCTAssertFalse(ProximityFollowUp.switchEnabled(owner: true, busy: false, proximity: 0, paired: true, pinOn: false))
        XCTAssertTrue(ProximityFollowUp.switchEnabled(owner: true, busy: false, proximity: 0, paired: true, pinOn: true))
        XCTAssertFalse(ProximityFollowUp.switchEnabled(owner: true, busy: true, proximity: 1, paired: false, pinOn: false))
        XCTAssertFalse(ProximityFollowUp.switchEnabled(owner: false, busy: false, proximity: 1, paired: true, pinOn: true))
        XCTAssertFalse(ProximityFollowUp.switchEnabled(owner: true, busy: false, proximity: nil, paired: true, pinOn: true))
        for text in ["Send failed", "Signal lost", "Timed out"] {
            XCTAssertEqual(ProximityFollowUp.closedResult(key: "proximity_key", sent: true, guided: false, reconnecting: true, nativeDrop: false), .reconnecting)
            let shown = ProximityFollowUp.dropNotice(text: text, pending: true, key: "proximity_key", sent: true, guided: false, reconnecting: true,
                                                     nativeDrop: false, retrying: true)
            XCTAssertEqual(SetupEnglish.drop(shown), text + " · reconnecting to confirm")
        }
        XCTAssertEqual(ProximityFollowUp.closedResult(key: "proximity_key", sent: false, guided: false, reconnecting: false, nativeDrop: false), .cancelledBeforeSending)
        XCTAssertEqual(SetupEnglish.drop(ProximityFollowUp.dropNotice(text: "Send failed", pending: true, key: "proximity_key", sent: false, guided: false,
                                                                     reconnecting: false, nativeDrop: false, retrying: true)), "Send failed · change cancelled")
        XCTAssertEqual(ProximityFollowUp.closedResult(key: "cruise_control", sent: true, guided: false, reconnecting: false, nativeDrop: true), .cancelledAfterDisconnection)
        XCTAssertEqual(ProximityFollowUp.closedResult(key: "proximity_key", sent: true, guided: true, reconnecting: false, nativeDrop: true), .cancelledAfterDisconnection)
        XCTAssertEqual(SetupEnglish.drop(ProximityFollowUp.dropNotice(text: "Connection lost", pending: false, key: nil, sent: false, guided: false,
                                                                     reconnecting: false, nativeDrop: true, retrying: true)), "Connection lost · retrying")
        XCTAssertEqual(SetupEnglish.drop(ProximityFollowUp.dropNotice(text: "Connection lost", pending: false, key: nil, sent: false, guided: false,
                                                                     reconnecting: false, nativeDrop: true, retrying: false)), "Connection lost")
        XCTAssertEqual(ProximityFollowUp.closedResult(key: "proximity_key", sent: true, guided: false, reconnecting: false, nativeDrop: false), .notChecked)
        XCTAssertEqual(SetupEnglish.drop(ProximityFollowUp.dropNotice(text: "Bluetooth off", pending: true, key: "proximity_key", sent: true, guided: false,
                                                                     reconnecting: false, nativeDrop: false, retrying: false)), "Bluetooth off · change not confirmed")
        XCTAssertTrue(!ProximityFollowUp.pinReadFirst(value: 0, pinFresh: false) && !ProximityFollowUp.pinReadFirst(value: 0, pinFresh: true))
        XCTAssertTrue(ProximityFollowUp.pinReadFirst(value: 1, pinFresh: false) && !ProximityFollowUp.pinReadFirst(value: 1, pinFresh: true))
        XCTAssertEqual(ProximityFollowUp.pairingEndedNotice(attempted: true, proximity: 1), .pairingEnded)
        XCTAssertEqual(ProximityFollowUp.pairingEndedNotice(attempted: true, proximity: 0), .pairingInactive)
        XCTAssertEqual(ProximityFollowUp.pairingEndedNotice(attempted: false, proximity: 1), .pairingInactive)
        XCTAssertEqual(ProximityFollowUp.pairingEndedNotice(attempted: true, proximity: nil), .pairingInactive)
        XCTAssertEqual(ProximityFollowUp.sectionNote(owner: true, ready: true, proximity: 1, paired: false, rechecking: false, pairingEnded: true), .pairingEnded)
        XCTAssertTrue(ProximityFollowUp.pairedNoticeSaysOn(proximity: 1) && !ProximityFollowUp.pairedNoticeSaysOn(proximity: 0))
    }

    // MARK: OwnerReleaseTest, OwnerReleaseDropTest, ReleaseHoldsTest

    func testReleaseOutcomes() {
        let sent: Int64 = 500_000, ut5MaxDrop = 257, remoteEnded = 19
        func drop(_ code: Int, _ after: Int64) -> OwnerRelease.Outcome {
            OwnerRelease.afterDrop(sent: true, nativeDrop: true, adapterOn: true, code: code, sentMs: sent, dropMs: sent + after)
        }
        XCTAssertEqual(OwnerRelease.QUICK_DROP_MS, 1000)
        for after: Int64 in [0, 1, 88, 500, 999, 1000] { XCTAssertEqual(drop(ut5MaxDrop, after), .RELEASED) }
        for code in [0, remoteEnded, 133, ut5MaxDrop] { XCTAssertEqual(drop(code, 88), .RELEASED) }
        XCTAssertTrue(OwnerRelease.forgetsProfile(drop(ut5MaxDrop, 88)) && !OwnerRelease.holds(drop(ut5MaxDrop, 88)))
        for after: Int64 in [1001, 1500, 3200, 6499, 60000] { XCTAssertEqual(drop(ut5MaxDrop, after), .NOT_CONFIRMED) }
        XCTAssertTrue(OwnerRelease.LINK_LOST == 8 && OwnerRelease.PHONE_ENDED == 22)
        XCTAssertEqual(drop(OwnerRelease.LINK_LOST, 88), .NOT_CONFIRMED)
        XCTAssertEqual(drop(OwnerRelease.PHONE_ENDED, 88), .NOT_CONFIRMED)
        XCTAssertEqual(OwnerRelease.afterDrop(sent: true, nativeDrop: true, adapterOn: false, code: ut5MaxDrop, sentMs: sent, dropMs: sent + 88), .NOT_CONFIRMED)
        XCTAssertEqual(OwnerRelease.afterDrop(sent: true, nativeDrop: false, adapterOn: true, code: ut5MaxDrop, sentMs: sent, dropMs: sent + 88), .NOT_CONFIRMED)
        XCTAssertEqual(drop(ut5MaxDrop, -1), .NOT_CONFIRMED)
        XCTAssertEqual(drop(ut5MaxDrop, Int64.min / 2), .NOT_CONFIRMED)
        for after: Int64 in [1001, 6500] {
            let o = drop(ut5MaxDrop, after)
            XCTAssertTrue(!OwnerRelease.forgetsProfile(o) && OwnerRelease.holds(o))
        }
        XCTAssertTrue(OwnerRelease.holds(OwnerRelease.unanswered(sent: true)))
        for code in [0, OwnerRelease.LINK_LOST, OwnerRelease.PHONE_ENDED, ut5MaxDrop] {
            for after: Int64 in [0, 88, 5000] {
                XCTAssertEqual(OwnerRelease.afterDrop(sent: false, nativeDrop: true, adapterOn: true, code: code, sentMs: sent, dropMs: sent + after), .NOT_SENT)
            }
        }
        XCTAssertEqual(OwnerRelease.afterDrop(sent: false, nativeDrop: false, adapterOn: false, code: ut5MaxDrop, sentMs: sent, dropMs: sent), .NOT_SENT)
        XCTAssertTrue(!OwnerRelease.holds(.NOT_SENT) && !OwnerRelease.forgetsProfile(.NOT_SENT))
        for o in OwnerRelease.Outcome.allCases {
            XCTAssertEqual(OwnerRelease.holds(o), o == .NOT_CONFIRMED)
            XCTAssertEqual(OwnerRelease.forgetsProfile(o), o == .RELEASED)
            XCTAssertFalse(OwnerRelease.holds(o) && OwnerRelease.forgetsProfile(o))
        }
        XCTAssertFalse(OwnerRelease.holds(OwnerRelease.reply(status: 1)))
        XCTAssertFalse(OwnerRelease.holds(OwnerRelease.reply(status: 0)))
        XCTAssertEqual(OwnerRelease.reply(status: 0), .RELEASED)
        for status in [1, 2, 0x7f, 255] { XCTAssertEqual(OwnerRelease.reply(status: status), .REJECTED) }
        XCTAssertEqual(OwnerRelease.unanswered(sent: true), .NOT_CONFIRMED)
        XCTAssertEqual(OwnerRelease.unanswered(sent: false), .NOT_SENT)
        XCTAssertTrue(OwnerRelease.offered(role: 0) && !OwnerRelease.offered(role: 1))
    }

    final class Disk {
        var held: [String] = [], owed: [String] = [], saves = 0
        func load() -> ReleaseHolds {
            ReleaseHolds(savedHeld: held, savedOwed: owed, store: { [unowned self] h, o in self.held = h; self.owed = o; self.saves += 1 })
        }
    }

    func testReleaseHolds() {
        let a = "a0000000-0000-4000-8000-00000000000a", b = "b0000000-0000-4000-8000-00000000000b"
        XCTAssertTrue(ReleaseHolds.cardLine(current: true, held: false) && ReleaseHolds.cardLine(current: true, held: true))
        XCTAssertTrue(ReleaseHolds.cardLine(current: false, held: true))
        XCTAssertFalse(ReleaseHolds.cardLine(current: false, held: false))
        var disk = Disk()
        var holds = disk.load()
        XCTAssertTrue(!holds.held(a) && holds.owed([a, b]) == nil)
        holds.ended(a, releaseSent: false)
        holds.ended(nil, releaseSent: true)
        holds.ended("", releaseSent: true)
        XCTAssertTrue(!holds.held(a) && disk.saves == 0)
        XCTAssertTrue(holds.retries(a, releaseSent: false))
        XCTAssertFalse(holds.retries(a, releaseSent: true))
        holds.ended(a, releaseSent: true)
        XCTAssertTrue(holds.held(a) && !holds.held(b))
        XCTAssertTrue(!holds.retries(a, releaseSent: false) && holds.retries(b, releaseSent: false))
        XCTAssertEqual(holds.owed([a, b]), a)
        var saves = disk.saves
        holds.ended(a, releaseSent: true)
        XCTAssertEqual(disk.saves, saves)
        XCTAssertTrue(!holds.held(nil) && holds.retries(nil, releaseSent: false))
        // A fresh process.
        disk = Disk()
        disk.load().ended(a, releaseSent: true)
        let restarted = disk.load()
        XCTAssertTrue(restarted.held(a) && !restarted.retries(a, releaseSent: false))
        XCTAssertEqual(restarted.owed([a]), a)
        XCTAssertNil(ReleaseHolds(savedHeld: nil, savedOwed: nil, store: nil).owed([a]))
        let odd = ReleaseHolds(savedHeld: [a, ""], savedOwed: [a, b], store: nil)
        XCTAssertTrue(odd.held(a) && !odd.held("") && !odd.held(b))
        XCTAssertTrue(odd.owed([a, b]) == a && !odd.held(b))
        // Answers.
        disk = Disk()
        holds = disk.load()
        holds.ended(a, releaseSent: true)
        holds.asked(a)
        XCTAssertTrue(holds.held(a) && holds.owed([a]) == nil)
        let again = disk.load()
        XCTAssertTrue(again.held(a) && again.owed([a]) == nil)
        saves = disk.saves
        again.asked(b)
        again.asked(nil)
        XCTAssertEqual(disk.saves, saves)
        // Clearing.
        disk = Disk()
        holds = disk.load()
        holds.ended(a, releaseSent: true)
        holds.ended(b, releaseSent: true)
        holds.end(a)
        XCTAssertTrue(!holds.held(a) && holds.held(b))
        XCTAssertTrue(!disk.load().held(a) && disk.load().held(b))
        XCTAssertNil(holds.owed([a]))
        XCTAssertTrue(!holds.held(b) && !disk.load().held(b))
        holds.ended(a, releaseSent: true)
        holds.prune(nil)
        XCTAssertFalse(holds.held(a))
        saves = disk.saves
        holds.end(a)
        holds.end(nil)
        holds.prune([a])
        XCTAssertEqual(disk.saves, saves)
    }

    // MARK: AdvertisedIdentityTest (manufacturer data; iOS has no raw scan record, so no fallback path)

    func testAdvertisedIdentityManufacturerData() {
        func mfr(_ marker: Int, _ pid: Int) -> AdvertisedIdentity.Result? {
            AdvertisedIdentity.parse(manufacturerData: [UInt8(marker), UInt8(pid & 255), UInt8(pid >> 8), 1, 2, 3, 4, 5, 6])
        }
        let r = mfr(0xb0, 0x5b9c)!
        XCTAssertTrue(r.pid == "23452" && r.marker == 0xb0 && r.transport == .standard)
        XCTAssertFalse(String(describing: r).contains("010203"))
        XCTAssertEqual(mfr(5, 27681)?.transport, .exo)
        XCTAssertEqual(mfr(4, 27681)?.transport, .standard)
        XCTAssertTrue(mfr(0, 27361)?.transport == .ldEbike && mfr(0, 27391)?.transport == .digitechEbike)
        XCTAssertTrue(mfr(0, 65535)?.pid == "65535" && mfr(0, 0)?.pid == "0" && mfr(0, 25381)?.pid == "25381")
        XCTAssertNil(AdvertisedIdentity.parse(manufacturerData: [0x00, 0x51]), "two data bytes: no model ID")
        XCTAssertNil(AdvertisedIdentity.parse(manufacturerData: []))
        // Every model ID the iPhone can read is a manufacturer-data one: never the fallback that FindNearby treats as unknown.
        XCTAssertEqual(FindNearby.modelId(r.pid, marker: r.marker), "23452")
    }
}

private extension Array where Element == UInt8 {
    /// A notification with its standard checksum recomputed.
    func fixedChecksum() -> [UInt8] {
        var p = self
        p[count - 3] = UInt8(p[0..<(count - 3)].reduce(0) { ($0 + Int($1)) & 255 })
        return p
    }
}
