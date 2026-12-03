// Bluetooth state restoration's decisions (Restoration.swift): how a restored peripheral is taken back, which one is
// kept, whether Volt connects after a relaunch, and the owner key before the first unlock.
import Foundation
import XCTest
@testable import VoltKit

final class RestorationTests: XCTestCase {
    func testARestoredPeripheralIsTakenBackStepByStepAndNeverRewritten() {
        typealias S = RestoredLink.State
        for state in [S.disconnected, .connecting, .disconnecting] {
            XCTAssertEqual(RestoredLink.step(state, hasService: true, hasCharacteristics: true, notifying: true), .connect)
        }
        XCTAssertEqual(RestoredLink.step(.connected, hasService: false, hasCharacteristics: false, notifying: false), .discoverServices)
        XCTAssertEqual(RestoredLink.step(.connected, hasService: true, hasCharacteristics: false, notifying: false), .discoverCharacteristics)
        XCTAssertEqual(RestoredLink.step(.connected, hasService: true, hasCharacteristics: true, notifying: false), .subscribe)
        XCTAssertEqual(RestoredLink.step(.connected, hasService: true, hasCharacteristics: true, notifying: true), .ready)
    }

    private let mine = UUID(), other = UUID(), third = UUID()

    private func facts(_ restored: [UUID], key: OwnerKeyStore.KeyState = .present, recording: Bool = false,
                       background: Bool = false, auto: Bool = true) -> Relaunch.Facts {
        Relaunch.Facts(restored: restored, activePeripheral: mine, key: key, recording: recording,
                       backgroundConnection: background, autoConnect: auto)
    }

    func testOnlyTheActiveScootersPeripheralIsKeptAndEveryOtherIsLetGo() {
        XCTAssertEqual(Relaunch.plan(facts([mine])), Relaunch.Plan(adopt: mine, release: [], connect: true))
        XCTAssertEqual(Relaunch.plan(facts([other, mine, third])), Relaunch.Plan(adopt: mine, release: [other, third], connect: true))
        // Another scooter only: let go, no key offered, nothing connects (nothing holds).
        XCTAssertEqual(Relaunch.plan(facts([other])), Relaunch.Plan(adopt: nil, release: [other], connect: false))
        // An active scooter with no identifier on this phone matches nothing restored.
        var noId = facts([other])
        noId.activePeripheral = nil
        XCTAssertEqual(Relaunch.plan(noId), Relaunch.Plan(adopt: nil, release: [other], connect: false))
    }

    func testWithNothingRestoredVoltConnectsOnlyByAndroidsWorkPolicy() {
        XCTAssertEqual(Relaunch.plan(facts([])), Relaunch.Plan(adopt: nil, release: [], connect: false))
        XCTAssertTrue(Relaunch.plan(facts([], recording: true)).connect, "isRecording() && !connected: connectLast")
        XCTAssertTrue(Relaunch.plan(facts([], background: true)).connect, "Background connection with auto_connect")
        XCTAssertFalse(Relaunch.plan(facts([], background: true, auto: false)).connect)
        XCTAssertTrue(Relaunch.plan(facts([other], recording: true)).connect, "a ride reconnects to its own scooter, never the other")
        XCTAssertNil(Relaunch.plan(facts([other], recording: true)).adopt)
    }

    func testNoKeyConnectsNothingButALockedKeychainStillCounts() {
        XCTAssertEqual(Relaunch.plan(facts([mine, other], key: .absent, recording: true)),
                       Relaunch.Plan(adopt: nil, release: [mine, other], connect: false))
        XCTAssertEqual(Relaunch.plan(facts([mine], key: .unreadable)), Relaunch.Plan(adopt: mine, release: [], connect: true))
    }

    /// A Keychain that refuses reads (errSecInteractionNotAllowed before the first unlock).
    private final class LockedBackend: SecretBackend {
        var locked = true
        var items: [String: Data] = [:]
        func read(account: String) throws -> Data? {
            if locked { throw SecretStoreError.keychain(-25308) }
            return items[account]
        }
        func write(_ data: Data, account: String) throws { items[account] = data }
        func delete(account: String) throws { items[account] = nil }
    }

    func testAKeychainLockedBeforeTheFirstUnlockNeverLooksLikeNoKey() throws {
        let backend = LockedBackend()
        let keys = OwnerKeyStore(backend: backend)
        let id = UUID()
        try keys.save("860012345678", for: id)
        XCTAssertEqual(keys.keyStateForOwnerCheck(id), .unreadable)
        XCTAssertTrue(keys.hasKey(for: id), "locked: still has its key")
        XCTAssertNil(keys.keyForOwnerCheck(id), "nothing is offered until it can be read")
        backend.locked = false
        XCTAssertEqual(keys.keyStateForOwnerCheck(id), .present)
        XCTAssertNotNil(keys.keyForOwnerCheck(id))
        XCTAssertEqual(keys.keyStateForOwnerCheck(UUID()), .absent)
        XCTAssertFalse(keys.hasKey(for: UUID()))
    }

    func testAnUnreadablePendingKeyNeverFallsBackToTheSavedOne() throws {
        final class PendingLocked: SecretBackend {
            var items: [String: Data] = [:]
            func read(account: String) throws -> Data? {
                if account.hasSuffix(".pending") { throw SecretStoreError.keychain(-25308) }
                return items[account]
            }
            func write(_ data: Data, account: String) throws { items[account] = data }
            func delete(account: String) throws { items[account] = nil }
        }
        let keys = OwnerKeyStore(backend: PendingLocked())
        let id = UUID()
        try keys.save("860012345678", for: id)
        XCTAssertEqual(keys.keyStateForOwnerCheck(id), .unreadable)
        XCTAssertNil(keys.keyForOwnerCheck(id))
    }
}
