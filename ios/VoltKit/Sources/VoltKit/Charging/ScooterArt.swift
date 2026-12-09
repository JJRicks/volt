// Which scooter pictures a build bundles, and the charging pictures' geometry measured on each set. The dev and GitHub
// builds bundle the NAVEE photos Android does (res/drawable-nodpi); the store flavour bundles our own drawings
// (store-art/res/drawable-nodpi, ios/App/Config/scooter-art.sh). Each drawing has its photo's file name and pixel size,
// but a few sit a pixel or three off the photo's rows, so the placements measured on the photos (ChargeFolded,
// ChargeWireModels: Android's tables, ported) are re-measured on the drawings here. iPhone only: Android has no store
// flavour yet.

/// The bundled picture set.
public enum ScooterArt: String, Sendable, CaseIterable {
    /// The NAVEE photos (res/drawable-nodpi): Android's pictures and its measurements.
    case photos
    /// Our own drawings (store-art/): the store flavour.
    case drawings

    /// The set a built app says it holds (its Info.plist's voltScooterArt, written by scooter-art.sh); photos when unsaid.
    public static func named(_ value: String?) -> ScooterArt { value == ScooterArt.drawings.rawValue ? .drawings : .photos }
}

extension ChargeFolded {
    /// The drawings' tyre rows where they differ from the photos' (store-art/tools/measure-geometry.py, Dec 9 2026). The
    /// row is the last one with alpha at least 128, the rule that gives 13 of the photos' 15 table rows; the ST3 Pro's
    /// and the N65i's photos have a soft floor edge, and their rows are the alpha box's bottom (474, 351). Every other
    /// drawing's row, and every drawing's size, is the photo's.
    static let DRAWING_TYRE_Y: [String: Int] = ["st3pro": 471, "n65i": 350, "n65iii": 521]

    /// The model's folded picture in this picture set, or nil when it has none.
    public static func forKey(_ key: String?, art: ScooterArt) -> Model? {
        guard let m = forKey(key) else { return nil }
        guard art == .drawings, let row = DRAWING_TYRE_Y[m.key] else { return m }
        return Model(key: m.key, width: m.width, height: m.height, tyreY: row)
    }
}

extension ChargeWireModels {
    /// The model's animated picture in this picture set, or nil when it keeps the plain picture. The two charging
    /// drawings were drawn on the photo's numbers (the cable's centre line, the cells' box, the dark panel), and
    /// re-measured on the drawings (Dec 9 2026) they hold within a pixel: the cable's centre within 0.8 px of the line at
    /// five points (its highlight sits 1.5 px above it), and at the sixth, over the tail, 2.9 px off where the photo is
    /// 3.4; the cells' box and panel exactly; and the tyres touch one row higher (686 and 679 against 687 and 680, 0.2 pt
    /// at the stage's size). So both sets share one table.
    public static func forKey(_ key: String?, art: ScooterArt) -> Model? { forKey(key) }
}
