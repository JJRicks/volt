// DEBUG only: the setup renders (-voltRender setup-…), on RenderSetup's in-memory model. Every key here is made up:
// RenderSetup.demoKey (ProtocolTest's identity) and the synthetic made key below, never a real scooter's.
//
//   setup-path | setup-path-newkey                         How would you like to set up? (the QR code, then New key chosen)
//   setup-qr                                                the QR code page (-voltCamera ask | denied | none)
//   setup-identity | setup-identity-invalid | setup-identity-backup     Enter owner key: typed, not a key, a backup's text
//   setup-newkey | setup-newkey-ticked                      Make a new owner key without and with "Scooter isn't in the NAVEE app"
//   setup-connect | setup-connect-checking | setup-connect-refused      Find your scooter: the list, the checklist, a refusal
//   setup-done | setup-done-made                            You're connected (a typed key, a made key)
//   setup-key                                               the made-key popup counting down (-voltMadeKeySaved YES: after a save)
//   setup-find                                              Find it nearby's list (-voltFindConfirm YES: the confirmation)
//   setup-path-rerun                                        the path page opened again from My scooters (Cancel)
//   setup-owner-file | setup-owner-file-found               Import your owner file: none chosen, a made-up file picked
//   setup-connect-cancelled                                 Find your scooter after Cancel (Try again)
//   setup-settings-checklist | setup-bluetooth-refused      Settings with no scooter (the checklist), and with Bluetooth refused

#if DEBUG
import Foundation
import VoltKit

enum SetupRenders {
    /// A made-up made key (0x88 and five fixed bytes).
    static let madeKey = NewOwnerKey.generate(rest: [0xA1, 0xB2, 0xC3, 0xD4, 0xE5])

    static func prepare(_ screen: String, model: AppModel, router: Router) {
        let session = SetupSession.shared
        session.reset()
        let demo = RenderSetup.demoKey
        switch screen {
        case "setup-path": router.path = [.setup(.path)]
        case "setup-path-newkey":
            session.path = .newKey
            router.path = [.setup(.path)]
        case "setup-qr": router.path = [.setup(.path), .setup(.qr)]
        case "setup-identity", "setup-identity-invalid", "setup-identity-backup":
            session.identityText = screen == "setup-identity" ? demo : screen == "setup-identity-invalid" ? "8600 12G4" : backupText
            session.name = screen == "setup-identity" ? "Commuter" : ""
            router.path = [.setup(.path), .setup(.identity)]
        case "setup-newkey", "setup-newkey-ticked":
            session.path = .newKey
            session.unownedTicked = screen == "setup-newkey-ticked"
            router.path = [.setup(.path), .setup(.newKey)]
        case "setup-connect":
            session.identityText = demo
            model.bluetooth.showDemoSightings()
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
        case "setup-owner-file", "setup-owner-file-found":
            SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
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
