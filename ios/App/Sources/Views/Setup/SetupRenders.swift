// DEBUG only: the setup renders (-voltRender setup-…), on RenderSetup's in-memory model. Every key here is made up:
// RenderSetup.demoKey (ProtocolTest's identity) and the synthetic made key below, never a real scooter's.
//
//   setup-path | setup-path-given                          Already have a key or a backup? (no answer; "No" given before)
//   setup-keep | setup-keep-not-sure                       Keep using the NAVEE app? (no answer; Not sure given before)
//   setup-ways-keep | setup-ways-volt-only | setup-ways-key | setup-ways-refused | setup-ways-none
//                                                           Best ways for you: keeping the NAVEE app; Volt only (the warning);
//                                                           a key or a backup; after a refused made key; no answers
//   setup-qr                                                the QR code page (-voltCamera ask | denied | none)
//   setup-identity | setup-identity-invalid | setup-identity-backup     Enter owner key: typed, not a key, a backup's text
//   setup-identity-refused                                  Enter owner key: 8600 12 typed, then a letter that isn't hex refused
//   setup-newkey | setup-newkey-ticked                      Make a new owner key without and with "Scooter isn't in the NAVEE app"
//   setup-connect | setup-connect-checking | setup-connect-refused      Find your scooter: the list, the checklist, a refusal
//   setup-done | setup-done-made                            You're connected (a typed key, a made key)
//   setup-key                                               the made-key popup counting down (-voltMadeKeySaved YES: after a save)
//   setup-find                                              Find it nearby's list (-voltFindConfirm YES: the confirmation)
//   setup-path-rerun                                        the path page opened again from My scooters (Cancel)
//   setup-owner-file | setup-owner-file-found               Import your owner file: none chosen, a made-up file picked
//   setup-connect-cancelled                                 Find your scooter after Cancel (Try again)
//   setup-settings-checklist | setup-bluetooth-refused      Settings with no scooter (the checklist), and with Bluetooth refused
//   setup-account | setup-account-invalid                   Use your NAVEE account number: a synthetic number, a refused one
//   setup-account-navee-id                                  the same with a synthetic 13-digit NAVEE ID (refused, guide link)
//   setup-account-already | setup-account-other | setup-account-refused
//                                                           Find your scooter after it: the key Volt has, a different saved
//                                                           key, the scooter refusing the key
//   setup-account-add | setup-account-add-other             Add a scooter's account number page for a saved scooter:
//                                                           Volt has this key, or another (accepted) one

#if DEBUG
import Foundation
import VoltKit

enum SetupRenders {
    /// A made-up made key (0x88 and five fixed bytes).
    static let madeKey = NewOwnerKey.generate(rest: [0xA1, 0xB2, 0xC3, 0xD4, 0xE5])
    /// A made-up account number (never a real account's) and its key, 880000BC614E.
    static let accountNumber = "12345678"
    static var accountKey: String { AccountNumberKey.key(accountNumber).key! }
    /// The account page's text for the render, read once by the page.
    static var accountText: String?
    /// Enter owner key shows a refused letter (its error and red boxes), read once by the page.
    static var keyRefused = false

    /// The answers behind a ways render (made-up riders; no key, profile or record involved).
    static func questions(_ screen: String, session: SetupSession) {
        switch screen {
        case "setup-ways-keep": session.have = SetupWays.HAVE_NO; session.navee = SetupWays.NAVEE_KEEP
        case "setup-ways-volt-only": session.have = SetupWays.HAVE_NO; session.navee = SetupWays.NAVEE_VOLT_ONLY
        case "setup-ways-key": session.have = SetupWays.HAVE_YES
        case "setup-ways-refused":
            session.have = SetupWays.HAVE_NO; session.navee = SetupWays.NAVEE_VOLT_ONLY
            session.recordRefusal(SetupWays.SHOWN_NEW_KEY_REFUSED)
        default: break
        }
    }

    static func prepare(_ screen: String, model: AppModel, router: Router) {
        let session = SetupSession.shared
        session.reset()
        accountText = nil
        keyRefused = false
        let demo = RenderSetup.demoKey
        switch screen {
        case "setup-path": router.path = [.setup(.path)]
        case "setup-path-given":
            session.have = SetupWays.HAVE_NO
            router.path = [.setup(.path)]
        case "setup-keep", "setup-keep-not-sure":
            session.have = SetupWays.HAVE_NO
            if screen == "setup-keep-not-sure" { session.navee = SetupWays.NAVEE_NOT_SURE }
            router.path = [.setup(.path), .setup(.keep)]
        case "setup-ways-keep", "setup-ways-volt-only", "setup-ways-key", "setup-ways-refused", "setup-ways-none":
            questions(screen, session: session)
            session.showWays(router: router)
        case "setup-qr": router.path = [.setup(.path), .setup(.qr)]
        case "setup-identity", "setup-identity-invalid", "setup-identity-backup":
            session.identityText = screen == "setup-identity" ? demo : screen == "setup-identity-invalid" ? "8600 12G4" : backupText
            session.name = screen == "setup-identity" ? "Commuter" : ""
            router.path = [.setup(.path), .setup(.identity)]
        case "setup-identity-refused":
            session.identityText = "8600 12"
            keyRefused = true
            router.path = [.setup(.path), .setup(.identity)]
        case "setup-newkey", "setup-newkey-ticked":
            session.path = .newKey
            session.unownedTicked = screen == "setup-newkey-ticked"
            router.path = [.setup(.path), .setup(.newKey)]
        case "setup-connect", "setup-connect-saved":
            session.identityText = demo
            model.bluetooth.showDemoSightings()
            if screen == "setup-connect-saved" {
                // F4: the list's chips: the active scooter is "Yours", another saved one "Saved".
                let sightings = model.bluetooth.sightings
                for (i, sighting) in sightings.prefix(2).enumerated() {
                    let s = SavedScooter(name: i == 0 ? "Commuter" : "Weekend", peripheralID: sighting.id,
                                         hardwareAddress: sighting.address?.text, advertisedPid: sighting.advertisedPid ?? "")
                    model.store.put(s)
                    if i == 0 { model.select(s.id) }
                }
            }
            router.path = [.setup(.path), .setup(.identity), .setup(.connect)]
        case "setup-connect-checking", "setup-connect-refused":
            let refused = screen == "setup-connect-refused"
            if refused { session.renderMade(madeKey) } else { session.identityText = demo }
            let s = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
            model.store.put(s)
            try? model.keys.save(refused ? madeKey : demo, for: s.id)
            model.makeTransport = { _, scheduler -> ConnectionTransport in
                if refused { return RenderSimulatedTransport(scheduler: scheduler, peripheral: s.peripheralID ?? UUID()) }
                return SetupStalledTransport()
            }
            session.scooterID = s.id
            model.connect(s.id)
            router.path = [.setup(.path), refused ? .setup(.newKey) : .setup(.identity), .setup(.connect)]
        case "setup-done", "setup-done-made":
            let made = screen == "setup-done-made"
            let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                 advertisedPid: "25382", serial: "N2538000US0000001")
            model.store.put(s)
            try? model.keys.save(made ? madeKey : demo, for: s.id)
            if made { session.renderMade(madeKey) }
            session.scooterID = s.id
            // The popup is the setup-key render's: here it was shown already.
            if made { MadeKeyPromptHost.recordShown(s.id, settings: model.settings) }
            router.path = [.setup(.done)]
        case "setup-key":
            let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                 advertisedPid: "25382", serial: "N2538000US0000001")
            let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
            _ = try? records.write(NewOwnerKey.key(s.id.uuidString), "02:00:00:00:00:01")
            try? model.keys.save(madeKey, for: s.id)
            session.renderMade(madeKey)
            session.scooterID = s.id
            model.store.put(s)
            model.select(s.id)
            router.path = [.setup(.done)]
        case "setup-path-rerun":
            router.path = [.settings, .scooters]
            SetupSession.open(router: router, rerun: true)
        case "setup-owner-file", "setup-owner-file-found", "setup-owner-file-too-big":
            SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
            // F4: a picked file over Android's 1 MiB (readLimited).
            if screen == "setup-owner-file-too-big" { session.ownerFileRefusal = .tooBig }
            if screen == "setup-owner-file-found", let file = SetupOwnerFile.read(Data(ownerFileText.utf8)) {
                SetupOwnerFileView.take(file, session: session)
            }
        case "setup-connect-cancelled":
            session.identityText = demo
            let s = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
            model.store.put(s)
            try? model.keys.save(demo, for: s.id)
            model.makeTransport = { _, _ -> ConnectionTransport in SetupStalledTransport() }
            session.scooterID = s.id
            model.connect(s.id)
            model.disconnect()
            router.path = [.setup(.path), .setup(.identity), .setup(.connect)]
        case "setup-settings-checklist":
            router.path = [.settings]
        case "setup-bluetooth-refused":
            model.bluetooth.showAvailability(.unauthorized)
            router.path = [.settings]
        case "setup-find":
            // A saved scooter whose address changed: its old address isn't heard; the UT5 MAX nearby can be it, the
            // other two models are hidden and counted.
            let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09",
                                 advertisedPid: "25382", serial: "N2538000US0000001")
            model.store.put(s)
            model.bluetooth.showDemoSightings()
            router.path = [.scooters, .setup(.find(s.id))]
        case "setup-account-navee-id":
            accountText = "1234567890123" // made up: a 13-digit number the size of a NAVEE ID
            router.path = [.setup(.path), .setup(.keep), .setup(.ways), .setup(.accountNumber)]
        case "setup-account", "setup-account-invalid":
            accountText = screen == "setup-account" ? "12 345 678" : "1234.5"
            session.name = screen == "setup-account" ? "Commuter" : ""
            router.path = [.setup(.path), .setup(.keep), .setup(.ways), .setup(.accountNumber)]
        case "setup-account-already", "setup-account-other", "setup-account-refused":
            session.useAccount(accountKey)
            // "Other": a key an owner check accepted (its serial saved), so another number's key is refused.
            let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382",
                                 serial: screen == "setup-account-other" ? "N2538000US0000001" : nil)
            if screen != "setup-account-refused" {
                // A scooter saved already, with this key or another one; the scan hears it.
                model.store.put(s)
                try? model.keys.save(screen == "setup-account-already" ? accountKey : demo, for: s.id)
            }
            model.bluetooth.showDemoSightings()
            // The demo sightings' first scooter (02:00:00:00:00:01, the saved one's address) is the one picked.
            let picked = model.bluetooth.sightings[0]
            model.makeTransport = { _, scheduler -> ConnectionTransport in
                if screen == "setup-account-refused" { return RenderSimulatedTransport(scheduler: scheduler, peripheral: picked.id) }
                return SetupStalledTransport()
            }
            router.path = [.setup(.path), .setup(.keep), .setup(.ways), .setup(.accountNumber), .setup(.connect)]
            // The pick, as the rider makes it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { SetupConnectView.add(picked, model: model, session: session) }
        case "setup-account-add", "setup-account-add-other":
            accountText = "12345678"
            model.bluetooth.showDemoSightings()
            let picked = model.bluetooth.sightings[0]
            let other = screen == "setup-account-add-other"
            let s = SavedScooter(name: "Commuter", peripheralID: picked.id, hardwareAddress: picked.address?.text, advertisedPid: "25382",
                                 serial: other ? "N2538000US0000001" : nil)
            model.store.put(s)
            try? model.keys.save(other ? demo : accountKey, for: s.id)
            router.path = [.add, .addKey(picked.id), .addAccount(picked.id)]
        default: break
        }
    }

    /// An owner setup file (ScooterProfiles.privateBackup's format), made up around the demo key.
    static var ownerFileText: String {
        "{\"format\": \"navee-offline-owner-v1\", \"name\": \"Commuter\", \"owner_" + "identity\": \""
            + RenderSetup.demoKey.replacingOccurrences(of: " ", with: "") + "\", \"role\": 0}"
    }

    /// A private backup's text, made up around the demo key (OwnerIdentityParser's capture fields).
    static var backupText: String {
        "{\"" + "identity\": \"" + RenderSetup.demoKey.replacingOccurrences(of: " ", with: "") + "\", \"" + "role\": 0}"
    }
}

/// Renders only: a connection that never gets past connecting (the checklist mid-way).
final class SetupStalledTransport: ConnectionTransport {
    weak var events: TransportEvents?
    var link: ScooterLink { fatalError("never ready") }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { nil }
    var advertisedPid: String? { nil }
    func open() { DispatchQueue.main.async { [weak self] in self?.events?.transportConnecting() } }
    func attach(_ session: Session) {}
    func shutdown() {}
}
#endif
