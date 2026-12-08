// A scooter's model name for the app's scooter list, ported from ModelRegistry.modelName (with its KNOWN table) in
// Volt's src/com/jjricks/volt/ModelRegistry.java, and its drive-mode label product (driveModeLabelProduct). Parity: ios/Parity/app-v1.json ("modelNames").
//
// The owner's answer (DeviceDescriptor.ownerModel, "Which model is it?") is SavedScooter.modelName's fallback, as in
// ModelRegistry.modelName.

public enum ModelNames {
    /// The UT5 MAX layer's name, else the name Volt knows for this exact advertised Model ID (an OEM-group or shared
    /// scooter with no identity conflict), else "" (the caller shows its generic wording).
    public static func modelName(_ d: DeviceIdentity) -> String {
        let resolution = ModelRegistry.resolve(d)
        if resolution.layer == .ut5Max { return "UT5 MAX" }
        // Java's known(): only an advertised Model ID names a model, and an unresolved identity keeps generic naming.
        guard !d.advertisedPid.isEmpty, !resolution.conflict,
              resolution.layer == .oemGroup || resolution.layer == .shared else { return "" }
        return known[d.advertisedPid] ?? ""
    }

    /// ModelRegistry.driveModeLabelProduct: which model's drive-mode names to use (Telemetry.drivingModeLabel's product),
    /// 0 for raw codes.
    public static func driveModeLabelProduct(_ d: DeviceIdentity) -> Int {
        let resolution = ModelRegistry.resolve(d)
        if resolution.layer == .ut5Max { return 2538 }
        guard !d.advertisedPid.isEmpty, !resolution.conflict, resolution.layer == .oemGroup || resolution.layer == .shared,
              known[d.advertisedPid] != nil else { return 0 }
        let pid = d.advertisedPid
        // The ST3 Pro's own table; the UT5 Ultra X assumed to share the UT5 MAX's names (maintainer, Nov 2026).
        if pid == "23452" { return 23452 }
        if pid == "25852" { return 2538 }
        // The XT5 Max: its tester answered 11 Walk, 2 Drive, 3 Sport (Dec 2026), on the GT5 Max's table.
        if pid == "25292" { return 25462 }
        return ["25462", "22131", "24162", "24182"].contains(pid) ? 25462 : 0
    }

    /// ModelRegistry.KNOWN's names by exact advertised Model ID (the photos and feature lists stay on Android for now).
    static let known: [String: String] = [
        "22131": "N65i", "23452": "ST3 Pro", "25462": "GT5 Max", "24182": "GT3 Max", "25852": "UT5 Ultra X",
        "24162": "XT5 Pro", "26202": "UT3 Max", "26192": "UT3 Pro", "25472": "UT5 Ultra", "27452": "NT3 Max",
        "25431": "NT5 Max", "25432": "NT5 Max", "26572": "NT5 Max+", "26582": "NT5 Ultra", "24492": "NT5 Ultra X",
        "25292": "XT5 Max", "24432": "XT5 Ultra", "25092": "N65i II", "25093": "N65i II", "24012": "ST3",
        "24412": "ST5 Pro", "25172": "ST5 Max", "24022": "GT3", "24032": "GT3 Pro", "25452": "GT5 Pro",
        "25463": "GT5 Max", "24422": "G5", "25182": "G5 Pro", "25192": "G5 Max", "25362": "S2", "26142": "S2",
        "23221": "S40", "23222": "S40", "23341": "S60", "23342": "S60", "23263": "V3 Pro", "23141": "V25 Series",
        "23142": "V25 Series", "23271": "V25 Pro Series", "23272": "V25 Pro Series", "24362": "V25i Pro II",
        "23281": "V40 Series", "23282": "V40 Series", "24372": "V40i Pro II", "26232": "V45i", "23291": "V50i Pro",
        "23292": "V50i Pro", "24382": "V50i Pro II", "23261": "V60i Pro", "23262": "V60i Pro", "24172": "EasyRide 20",
        "24222": "EasyRide 25 Pro", "26342": "E20 Lite", "25732": "E25 Go", "26112": "E45 Pro", "26122": "E60 Pro",
        "26432": "E60 Pro", "23531": "P50", "25042": "K100", "25052": "K100 Pro", "25062": "K100 Max",
    ]
}
