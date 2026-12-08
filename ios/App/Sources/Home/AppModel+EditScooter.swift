// My scooters › Edit scooter's saves (MoreScreen.editScooter's Save name) and the owner's model answer
// (MainActivity.rememberModel), for any saved scooter, not only the one Home shows.
import Foundation
import VoltKit

extension AppModel {
    /// MoreScreen.editScooter's Save name: the trimmed name for this scooter (no longer a restore's default name), the
    /// live connection's title following at once. The words to show under the field for a blank name, else nil (also
    /// when the scooter has gone meanwhile: the sheet just closes, as Android's dismiss).
    func renameScooter(_ id: UUID, _ typed: String) -> String? {
        guard let name = EditScooter.savedName(typed) else { return TextCatalog.string("more_scooters_enter_name") }
        guard var s = store.scooter(id) else { return nil }
        s.name = name
        store.put(s)
        AppBackupStorage.nameTyped(defaults: settings, id)
        if let c = connection, !c.isSimulated, c.scooterID == id { c.renamed(displayName(s)) }
        objectWillChange.send()
        return nil
    }

    /// MainActivity.rememberModel: keeps the owner's answer on that scooter, so Volt names and pictures it until Volt can
    /// identify it itself (ModelRegistry.ownerModel). A listed model replaces any earlier answer; Not sure clears it only
    /// when the owner chose it in Edit scooter (`cleared`). A name Volt chose itself follows the answer, as it follows an
    /// identified model: the empty name, or a restored name Android chose (name_default). A connection to this scooter
    /// takes the answer at once.
    func rememberModel(_ id: UUID, _ choice: ScooterModels.Choice?, cleared: Bool) {
        guard var s = store.scooter(id), let model = EditScooter.remembered(choice, saved: s.ownerModel, cleared: cleared) else { return }
        s.ownerModel = model
        if !s.name.isEmpty && AppBackupStorage.nameIsDefault(defaults: settings, id) { s.name = "" }
        store.put(s)
        if let c = connection, !c.isSimulated, c.scooterID == id {
            c.session?.ownerModel = model
            c.renamed(displayName(s))
        }
        objectWillChange.send()
    }

    /// OwnerRelease.offered: Release only on an owner's (role 0) profile, as Android's Edit scooter offers it.
    func releaseOffered(_ id: UUID) -> Bool {
        OwnerRelease.offered(role: AppBackupStorage.profileRole(defaults: settings, id))
    }
}
