// Couldn't connect (Android's MainActivity.maybeOfferConnectionReport, showConnectionReportOffer and
// showConnectionPicker over ConnectionReport): after two failed attempts on a scooter that has never connected, Volt
// offers once per app session to email its connection details. Send details asks which scooter this is, then a Mail
// draft (or the share sheet) opens with the redacted details to read before sending. The answer is kept per scooter
// under connect_report_<id>: "never", "sent" or "later:<wall ms>". Nothing goes anywhere unless the owner sends it.
import Foundation
import VoltKit

/// One run of the Couldn't connect sheet, for one saved scooter.
struct ConnectReportFlow: Identifiable, Hashable {
    let id = UUID()
    let scooter: UUID
}

extension AppModel {
    /// Scooters offered this app session (Android's static connectOffered).
    @MainActor static var connectOffered = Set<String>()

    /// The scooter to offer the report for now, or nil (maybeOfferConnectionReport, once the screen allows it): a real
    /// scooter's connection that ended (Android's DISCONNECTED: not trying, not connected), the active scooter, saved
    /// with a key, never connected (Profile.lastConnected == 0: kept with the profile, and in backups), not offered this
    /// session, with two failed attempts in this session's journal and a stored answer that lets Volt ask.
    @MainActor func connectReportScooter(nowMs: Int64) -> SavedScooter? {
        guard let c = connection, !c.isSimulated, AppModel.disconnected(c.phase), let s = activeScooter, c.scooterID == s.id,
              keys.hasKey(for: s.id), !AppModel.connectOffered.contains(s.id.uuidString) else { return nil }
        let profile = s.id.uuidString
        guard ConnectionReport.due(neverConnected: AppBackupStorage.profileLastConnected(defaults: settings, s.id) == 0, connectJournal.records(profile),
                                   stored: settings.string(forKey: ConnectionReport.PREFIX + profile), nowMs: nowMs) else { return nil }
        return s
    }

    /// The owner's answer for this scooter: "never", "sent" or ReportInvite.later(now).
    func answerConnectReport(_ id: UUID, _ answer: String) {
        settings.set(answer, forKey: ConnectionReport.PREFIX + id.uuidString)
    }

    /// The email (showConnectionPicker's send): this session's attempts and safe activity lines for the scooter, the
    /// owner's model answer first, nothing attached. iOS has no advertised transport hint, so it reads "unknown"; the MTU
    /// is the last link's (CoreBluetooth's longest write without response plus 3), else 23 as on an Android phone whose
    /// link never came up.
    /// The key's route as the report says it (KeyRoute.reported, #994): MADE for a key with a made key's record, else
    /// the saved word (unknown when none). Never the key.
    func reportKeyRoute(_ id: UUID) -> String {
        let record = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))).get(NewOwnerKey.key(id.uuidString))
        return KeyRoute.reported(AppBackupStorage.keyRoute(defaults: settings, id), record)
    }

    func connectReportDraft(_ id: UUID, choice: ScooterModels.Choice?) -> ReportDraft {
        let profile = id.uuidString
        let c = connection?.scooterID == id ? connection : nil
        let modelId = c?.reportModelId ?? saved.first { $0.id == id }?.advertisedPid ?? ""
        let json = ConnectionReport.json(appVersion: AppModel.appVersion, iosVersion: AppModel.iosVersion, phone: AppModel.phoneModel,
                                         modelId: modelId, transport: "unknown", mtu: connectJournal.linkMtu(profile) ?? 23,
                                         records: connectJournal.records(profile), activity: connectJournal.activity(profile),
                                         keyRoute: reportKeyRoute(id), setup: SetupSession.shared.report(for: id))
        return ReportDraft(subject: ConnectionReport.subject(modelId), body: ConnectionReport.body(json, model: choice, modelId: modelId),
                           file: nil) { [weak self] in
            self?.answerConnectReport(id, "sent")
            self?.rides.notify(TextCatalog.string("main_report_thanks_details"))
        }
    }
}
