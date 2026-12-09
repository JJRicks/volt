// Setup's questions and "Best ways for you" (2.0.8, #994): the pages each answer leads to, Back and Change, Set up
// another way after a refusal, what the connection report says, and that no answer ever touches a key (Android's
// SetupQuestionsValidation, NewOwnerKeyValidation.refusalKeeps and TypedKeyOfferValidation.changeAnswersKeepsKey).
// Every key and address here is made up.

import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SetupQuestionsTests: XCTestCase {
    private var suite = ""
    private var settings: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "volt-setup-questions-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        SetupSession.shared.reset()
    }

    override func tearDown() {
        SetupSession.shared.reset()
        settings.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func model() -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
    }

    // MARK: the pages each answer leads to

    func testFirstTimeKeepingTheNaveeAppGetsTheAccountNumber() {
        let router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false)
        XCTAssertEqual(router.path, [.setup(.path)], "Get started opens the first question")
        s.answerHave(SetupWays.HAVE_NO, router: router)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.keep)])
        for navee in [SetupWays.NAVEE_KEEP, SetupWays.NAVEE_NOT_SURE] {
            router.path = [.setup(.path), .setup(.keep)]
            s.answerNavee(navee, router: router)
            XCTAssertEqual(router.path, [.setup(.path), .setup(.keep), .setup(.ways)], "no checklist on the iPhone")
            XCTAssertEqual(s.path, .account, "the account number starts chosen")
            XCTAssertFalse(s.ranking.removeFromNaveeFirst)
            XCTAssertEqual(SetupWaysView.summary(s), SetupText.summaryKeep)
            XCTAssertEqual(s.ranking.other.first { $0.route == SetupWays.NEW_KEY }?.detail, .ONLY_WITHOUT_NAVEE)
        }
        XCTAssertEqual(SetupWaysView.detail(.account, .ON_THIS_IPHONE), "This iPhone · a capture app · about 10 min")
        XCTAssertEqual(SetupWaysView.detail(.newKey, .ONLY_WITHOUT_NAVEE), "Only if you stop using the NAVEE app")
    }

    func testVoltOnlyRanksTheNewKeyFirstUnderTheWarning() {
        let router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
        XCTAssertEqual(s.path, .newKey)
        XCTAssertEqual(s.ranking.best.map(\.route), [SetupWays.NEW_KEY], "the one best way")
        XCTAssertTrue(s.ranking.removeFromNaveeFirst, "with the warning card above it")
        XCTAssertEqual(SetupText.removeFirst,
                       "If this scooter is in the NAVEE app, remove it there first. A scooter that still has an owner there refuses a new key.")
        XCTAssertEqual(s.ranking.other.first?.route, SetupWays.ACCOUNT)
        XCTAssertEqual(SetupWaysView.detail(.account, s.ranking.other.first!.detail), "Keeps the NAVEE app working")
        XCTAssertEqual(SetupWaysView.summary(s), SetupText.summaryVoltOnly)
        // Continue opens Make a new owner key, whose own page and tick gate are unchanged.
        SetupWaysView.continueWay(session: s, router: router)
        XCTAssertEqual(router.path.last, .setup(.newKey))
    }

    func testAKeyOrABackupSkipsTheNaveeQuestion() {
        let router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: true)
        s.answerHave(SetupWays.HAVE_YES, router: router)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.ways)])
        XCTAssertEqual(s.path, .restore)
        XCTAssertEqual(s.ranking.best.map(\.route), ["restore", "qr", "backup", "identity", "account"])
        XCTAssertEqual(SetupWaysView.detail(.account, .USUAL), "Shown in My scooters in Volt on another phone")
        XCTAssertEqual(SetupWaysView.summary(s), SetupText.summaryKey)
        // Every way's Continue opens its own page.
        let pages: [(SetupFlow.Path, SetupStep)] = [(.qr, .qr), (.ownerFile, .ownerFile), (.identity, .identity), (.account, .accountNumber),
                                                     (.newKey, .newKey)]
        for (way, page) in pages {
            router.path = [.setup(.path), .setup(.ways)]
            s.path = way
            SetupWaysView.continueWay(session: s, router: router)
            XCTAssertEqual(router.path.last, .setup(page), "\(way)")
        }
    }

    /// The answer and way cards' icons and the warning's triangle are Android's drawings, never the fallback circle.
    func testTheNewIconsAreDrawn() {
        for key in ["screen", "edit", "warn", "lock", "plus", "download", "chevron"] {
            XCTAssertTrue(VoltLineIcon.drawn.contains(key) || VoltLineIcon.drawnForSetup.contains(key), key)
        }
    }

    // MARK: Back and Change

    func testChangeAndBackWalkTheQuestionsAndKeepTheAnswers() {
        let router = Router(), s = SetupSession.shared
        router.path = [.settings, .scooters]
        SetupSession.open(router: router, rerun: true)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
        XCTAssertEqual(router.path, [.settings, .scooters, .setup(.path), .setup(.keep), .setup(.ways)])
        s.changeAnswers(router: router)
        XCTAssertEqual(router.path, [.settings, .scooters, .setup(.path)], "Change: the first question, over where setup was opened")
        XCTAssertEqual(s.have, SetupWays.HAVE_NO, "the answer stays, outlined")
        XCTAssertEqual(s.navee, SetupWays.NAVEE_VOLT_ONLY)
        // A different first answer re-ranks; the old NAVEE answer no longer counts.
        s.answerHave(SetupWays.HAVE_YES, router: router)
        XCTAssertEqual(router.path, [.settings, .scooters, .setup(.path), .setup(.ways)])
        XCTAssertFalse(s.ranking.removeFromNaveeFirst)
        XCTAssertEqual(s.path, .restore)
        // Back from a way's page returns to the ways with that way still chosen.
        s.path = .identity
        router.path.append(.setup(.identity))
        router.path.removeLast()
        XCTAssertEqual(router.path.last, .setup(.ways))
        XCTAssertEqual(s.path, .identity)
    }

    /// Welcome's owner-file link, then Back: the ways with no answers rank the copy route (never a new key), and Back
    /// again is the first question (review F09).
    func testNoFirstAnswerNeverRanksANewKey() {
        let router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
        router.path.removeLast()
        XCTAssertEqual(router.path, [.setup(.path), .setup(.ways)])
        XCTAssertEqual(s.ranking.first, SetupWays.ACCOUNT)
        XCTAssertEqual(s.path, .ownerFile, "the way picked stays chosen")
        XCTAssertNil(SetupWaysView.summary(s))
        s.navee = SetupWays.NAVEE_VOLT_ONLY
        XCTAssertNotEqual(s.ranking.first, SetupWays.NEW_KEY, "Volt only without the first answer")
        XCTAssertEqual(s.questionStack, [.setup(.path), .setup(.ways)])
    }

    // MARK: refusals

    func testShownWords() {
        let rejected = L.failure(.ownerRejected(1))
        XCTAssertEqual(SetupConnectAttempt.shownWord(rejected, made: true, fromAccount: false), SetupWays.SHOWN_NEW_KEY_REFUSED)
        XCTAssertEqual(SetupConnectAttempt.shownWord(rejected, made: false, fromAccount: true), SetupWays.SHOWN_ACCOUNT_REFUSED)
        XCTAssertEqual(SetupConnectAttempt.shownWord(L.keptPreviousKey, made: false, fromAccount: true), SetupWays.SHOWN_ACCOUNT_REFUSED)
        XCTAssertEqual(SetupConnectAttempt.shownWord(rejected, made: false, fromAccount: false), SetupWays.SHOWN_OWNER_REJECTED)
        XCTAssertNil(SetupConnectAttempt.shownWord(nil, made: true, fromAccount: false))
        XCTAssertNil(SetupConnectAttempt.shownWord("Timed out", made: true, fromAccount: true), "not a refusal")
    }

    /// A scooter refused the made key: Set up another way goes to the ways, re-ranked, the copy route first and chosen,
    /// the new key under Other ways with its usual line and no warning (review F06), for the rest of this setup.
    func testAfterARefusedMadeKeyTheNewKeyIsNoLongerRecommended() {
        let m = model(), router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
        XCTAssertEqual(s.path, .newKey)
        router.path += [.setup(.newKey), .setup(.connect)]
        s.recordRefusal(SetupConnectAttempt.shownWord(L.failure(.ownerRejected(1)), made: true, fromAccount: false))
        SetupConnectView.anotherWay(model: m, session: s, router: router)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.keep), .setup(.ways)])
        XCTAssertEqual(s.path, .account)
        XCTAssertFalse(s.ranking.removeFromNaveeFirst)
        XCTAssertEqual(s.ranking.other.first { $0.route == SetupWays.NEW_KEY }?.detail, .USUAL)
        // Changing answers doesn't bring it back; a new setup does.
        s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
        XCTAssertNotEqual(s.ranking.first, SetupWays.NEW_KEY)
        s.reset()
        XCTAssertFalse(s.newKeyRefused)
        XCTAssertNil(s.refusalShown)
    }

    /// A refused account number: its own Set up another way returns to the ways with the account number chosen, and
    /// setup keeps pointing at the refused key's scooter so a corrected number replaces it (review F07).
    func testARefusedAccountNumberHasAWayBackToTheNumber() {
        let m = model(), router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_KEEP, router: router)
        let created = UUID()
        s.createdID = created; s.scooterID = created
        router.path += [.setup(.accountNumber), .setup(.connect)]
        s.path = .ownerFile
        SetupConnectView.accountAnotherWay(model: m, session: s, router: router)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.keep), .setup(.ways)])
        XCTAssertEqual(s.path, .account, "Continue opens the number page again")
        XCTAssertEqual(s.createdID, created, "setup still points at the refused key's scooter")
        // The footer: the number's way back only after an account refusal, never beside the made key's link.
        XCTAssertTrue(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false, refusedAccountKey: true).numberWay)
        XCTAssertFalse(SetupLayout.connectFooter(busy: true, tried: true, refusedMadeKey: false, refusedAccountKey: true).numberWay)
        XCTAssertFalse(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false, tiedTypedKey: true,
                                                 refusedAccountKey: true).numberWay, "tied: #989's link instead")
        XCTAssertFalse(SetupLayout.connectFooter(busy: false, tried: true, refusedMadeKey: false).numberWay)
    }

    // MARK: no answer touches a key

    /// TypedKeyOfferValidation.changeAnswersKeepsKey: after a typed key went to a scooter, going back and answering
    /// differently leaves every saved scooter, key and record, and setup's pointers, as they were.
    func testChangingAnswersNeverTouchesAKey() throws {
        let m = model(), router = Router(), s = SetupSession.shared
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0A", advertisedPid: "25382")
        m.store.put(a)
        try m.keys.save("860012345678", for: a.id)
        _ = try AccountKeyOffers.Records(settings).write(NewOwnerKey.key(a.id.uuidString), "02:00:00:00:00:0A")
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_YES, router: router)
        s.identityText = "860012345678"; s.createdID = a.id; s.scooterID = a.id
        let before = (m.store.scooters, m.keys.keyText(for: a.id), AccountKeyOffers.Records(settings).get(NewOwnerKey.key(a.id.uuidString)),
                      settings.dictionaryRepresentation().keys.sorted())
        for (have, navee) in [(SetupWays.HAVE_NO, SetupWays.NAVEE_VOLT_ONLY), (SetupWays.HAVE_NO, SetupWays.NAVEE_KEEP),
                              (SetupWays.HAVE_YES, nil), (SetupWays.HAVE_NO, SetupWays.NAVEE_NOT_SURE)] {
            s.changeAnswers(router: router)
            s.answerHave(have, router: router)
            if let navee { s.answerNavee(navee, router: router) }
            XCTAssertEqual(m.store.scooters, before.0)
            XCTAssertEqual(m.keys.keyText(for: a.id), before.1)
            XCTAssertEqual(AccountKeyOffers.Records(settings).get(NewOwnerKey.key(a.id.uuidString)), before.2)
            XCTAssertEqual(settings.dictionaryRepresentation().keys.sorted(), before.3, "nothing written to settings")
            XCTAssertEqual(s.createdID, a.id); XCTAssertEqual(s.scooterID, a.id)
            XCTAssertEqual(s.identityText, "860012345678")
        }
    }

    /// Make a new owner key's "Copy its key instead": the iPhone's copy route (the account number), chosen, with the
    /// ways behind it.
    func testCopyInsteadOpensTheAccountNumberOverTheWays() {
        let router = Router(), s = SetupSession.shared
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
        router.path.append(.setup(.newKey))
        SetupNewKeyView.copyInstead(router: router, session: s)
        XCTAssertEqual(router.path, [.setup(.path), .setup(.keep), .setup(.ways), .setup(.accountNumber)])
        XCTAssertEqual(s.path, .account)
    }

    // MARK: the connection report

    func testTheReportSaysHowSetupWentForItsOwnScooterOnly() throws {
        let m = model(), router = Router(), s = SetupSession.shared
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0B", advertisedPid: "25382")
        let b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0C", advertisedPid: "25382")
        m.store.put(a); m.store.put(b)
        try m.keys.save("880000BC614E", for: a.id)
        AppBackupStorage.keyRouteSaved(defaults: settings, a.id, route: KeyRoute.ACCOUNT_ID)
        SetupSession.open(router: router, rerun: false)
        s.answerHave(SetupWays.HAVE_NO, router: router)
        s.answerNavee(SetupWays.NAVEE_KEEP, router: router)
        s.createdID = a.id; s.scooterID = a.id
        s.recordRefusal(SetupWays.SHOWN_ACCOUNT_REFUSED)
        let body = m.connectReportDraft(a.id, choice: nil).body
        let setup = try section(body)
        XCTAssertEqual(setup["key_route"] as? String, "account_id")
        XCTAssertEqual(setup["route"] as? String, "account")
        XCTAssertEqual(setup["recorded"] as? Bool, true)
        XCTAssertEqual(setup["way"] as? String, "account")
        XCTAssertEqual(setup["keeps_navee"] as? String, "yes")
        XCTAssertEqual(setup["refusal_shown"] as? String, "account_refused")
        XCTAssertFalse(body.contains("880000BC614E") || body.contains("12345678"), "never the key or a number")
        // Another scooter: its route, and setup's record left out.
        let other = try section(m.connectReportDraft(b.id, choice: nil).body)
        XCTAssertEqual(other["key_route"] as? String, "unknown")
        XCTAssertEqual(other["recorded"] as? Bool, false)
        XCTAssertNil(other["way"])
        // After setup ends: nothing recorded.
        s.reset()
        XCTAssertEqual(try section(m.connectReportDraft(a.id, choice: nil).body)["recorded"] as? Bool, false)
    }

    /// Review F01: Cancel, Skip and Go to Home end setup before the Couldn't-connect offer can show (it waits for setup's
    /// pages to close), so the report keeps the ended setup's section for its scooter until another setup opens.
    func testTheReportKeepsTheSetupThatJustEnded() throws {
        let m = model(), s = SetupSession.shared
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0D", advertisedPid: "25382")
        let b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0E", advertisedPid: "25382")
        m.store.put(a); m.store.put(b)
        for (end, rerun) in [("leave", true), ("finish", false)] {
            let router = Router()
            router.path = rerun ? [.settings] : []
            SetupSession.open(router: router, rerun: rerun)
            s.answerHave(SetupWays.HAVE_NO, router: router)
            s.answerNavee(SetupWays.NAVEE_VOLT_ONLY, router: router)
            s.scooterID = a.id
            s.recordRefusal(SetupWays.SHOWN_NEW_KEY_REFUSED)
            if end == "leave" { SetupBack.leave(router: router, session: s) } else { SetupBack.finish(router: router, session: s) }
            XCTAssertNil(s.scooterID, end)
            let kept = try section(m.connectReportDraft(a.id, choice: nil).body)
            XCTAssertEqual(kept["recorded"] as? Bool, true, end)
            XCTAssertEqual(kept["way"] as? String, "new_key", end)
            XCTAssertEqual(kept["keeps_navee"] as? String, "no", end)
            XCTAssertEqual(kept["refusal_shown"] as? String, "new_key_refused", end)
            XCTAssertEqual(try section(m.connectReportDraft(b.id, choice: nil).body)["recorded"] as? Bool, false, "\(end): another scooter")
            // Another setup opening drops it.
            SetupSession.open(router: router, rerun: false)
            XCTAssertEqual(try section(m.connectReportDraft(a.id, choice: nil).body)["recorded"] as? Bool, false, end)
        }
    }

    /// Review F04: a setup with no way set (Add a scooter's QR card skips the questions) reports way "unknown", as
    /// Android's SetupWays.way(null) for an unset KEY_PATH.
    func testAnUnsetWayReportsUnknown() throws {
        let m = model(), s = SetupSession.shared
        let a = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0F", advertisedPid: "25382")
        m.store.put(a)
        s.reset()
        s.scooterID = a.id
        XCTAssertFalse(s.pathSet)
        let unset = try section(m.connectReportDraft(a.id, choice: nil).body)
        XCTAssertEqual(unset["recorded"] as? Bool, true)
        XCTAssertEqual(unset["way"] as? String, "unknown")
        s.path = .qr
        XCTAssertEqual(try section(m.connectReportDraft(a.id, choice: nil).body)["way"] as? String, "qr")
        s.reset()
        XCTAssertFalse(s.pathSet, "reset forgets the way")
    }

    private func section(_ body: String) throws -> [String: Any] {
        let start = try XCTUnwrap(body.range(of: "{")?.lowerBound)
        let end = try XCTUnwrap(body.range(of: "}", options: .backwards)?.upperBound)
        let tree = try JSONSerialization.jsonObject(with: Data(body[start..<end].utf8)) as! [String: Any]
        return try XCTUnwrap(tree["setup"] as? [String: Any])
    }
}
