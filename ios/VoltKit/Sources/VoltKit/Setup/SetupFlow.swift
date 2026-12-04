// The first-run setup's decisions on the iPhone (App/Sources/Views/Setup), as OnboardingScreen.java makes them: which
// ways to an owner key are offered, what the identity step shows and when Save and continue works, what a QR code's
// text becomes, the connect step's four checklist rows, and when the made-key popup is due. Pure, so it is tested here.

public enum SetupFlow {
    /// The ways to an owner key the iPhone offers, in its order. Android's are WEBADB, NEW_KEY, RESTORE, CAPTURE,
    /// SHIZUKU, BACKUP, TYPED; the three computer and Shizuku routes copy the key off an Android phone, which an iPhone
    /// can't, so the QR code takes their place (a key shown as a QR code).
    public enum Path: String, CaseIterable, Sendable {
        case qr
        case newKey = "new_key"
        /// Restore Volt backup (Android's RESTORE): the backup screens' Restore.
        case restore
        /// Import an owner setup file (Android's BACKUP): a navee-owner-setup.json or private backup picked in Files.
        case ownerFile = "backup"
        case identity
    }

    /// Android's order with its Android-only routes left out: the QR code in the copy routes' place, Make a new owner
    /// key, Restore Volt backup, Import an owner setup file, then the typed key.
    public static func paths() -> [Path] { [.qr, .newKey, .restore, .ownerFile, .identity] }

    /// What the identity step's status line says.
    public enum Status: Equatable, Sendable {
        case none
        /// A private backup's text was recognised (OnboardingScreen: onboarding_identity_backup_owner).
        case backupOwner
        /// A private backup's text for a shared rider (onboarding_identity_backup_shared): taken as role 1.
        case backupShared
        /// Not a key (onboarding_identity_hex_only).
        case hexOnly
    }

    public struct Identity: Equatable, Sendable {
        /// The twelve boxes' characters (OwnerIdentityParser.identityStep's display).
        public let display: String
        /// The boxes show the refusal colour.
        public let invalid: Bool
        public let status: Status
        /// The key Save and continue keeps (twelve upper-case hex digits), or nil when Save is off.
        public let key: String?
        /// Its role (OwnerIdentityParser's): 0 the owner, 1 a shared rider, saved with the scooter and sent at the owner
        /// check (Protocol.auth's role), as Android's ScooterProfiles.create(name, identity, role).
        public let role: Int
    }

    /// enterIdentity's update(): Save works once the text parses; a recognised backup says so; anything else that
    /// isn't still typing hex says "Only 0–9 and A–F."
    public static func identity(_ raw: String) -> Identity {
        let step = OwnerIdentityParser.identityStep(raw)
        let parsed = step.parsed
        var status = Status.none
        if let parsed, !step.typing { status = parsed.role == 1 ? .backupShared : .backupOwner }
        else if !step.typing && !JavaChars.trim(JavaChars.units(raw)[...]).isEmpty { status = .hexOnly }
        return Identity(display: step.display, invalid: step.invalid, status: status, key: parsed?.identity, role: parsed?.role ?? 0)
    }

    /// A QR code's text, read by the camera: it goes into the identity step exactly as typed or pasted text does,
    /// when that step would take it; else nil (the scanner says it isn't a key and keeps looking).
    public static func qrText(_ text: String) -> String? {
        guard text.utf16.count <= OwnerIdentityParser.maxInput, OwnerIdentityParser.identityStepParse(text) != nil else { return nil }
        return text
    }

    /// The connect step's checklist (Found your scooter, Bluetooth connected, Checking owner key, Saving this scooter).
    public enum Row: Int, CaseIterable, Sendable { case found = 0, bluetooth, checking, saving }
    public enum RowState: Equatable, Sendable { case notYet, inProgress, done }

    /// How far a connection got: nothing picked, picked and connecting, the link is up (owner check), the owner check
    /// passed (opening), ready.
    public enum Stage: Int, Comparable, Sendable {
        case looking = 0, connecting, checking, opening, ready
        public static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// Each row's state for a stage: rows before the current one are done, the current one is in progress.
    public static func rows(_ stage: Stage) -> [RowState] {
        Row.allCases.map { row in
            if stage == .ready || row.rawValue < stage.rawValue { return .done }
            return row.rawValue == stage.rawValue ? .inProgress : .notYet
        }
    }

    /// MadeKeyPrompt.due for a saved scooter on the iPhone: a key Volt made here (its record exists), accepted by the
    /// scooter (a serial saved: Add's scan address alone doesn't count, as for the tie), not shown yet.
    public static func madeKeyDue(record: String?, profileId: String, key: String?, savedAddress: String?, serial: String?,
                                  shownFor: String?) -> Bool {
        let accepted = NewOwnerKey.acceptedAddress(saved: savedAddress, serial: serial)
        return MadeKeyPrompt.due(madeHere: record != nil, profileId: profileId, identity: key, savedMac: accepted, shownFor: shownFor)
    }
}
