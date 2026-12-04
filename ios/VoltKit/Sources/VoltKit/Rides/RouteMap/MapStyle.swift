// MapStyle.java, line for line: the online maps' one style setting, dark or light (owner, Nov 23 2026), shared by the
// ride maps and the Just back card. Three states under KEY: never picked (absent), which follows the app's theme; and a
// pick, dark or light, kept in either theme until the next flip. A flip always saves a pick. Any other stored value
// reads as never picked. On the iPhone the dark style is Apple's own dark map (IOS-ANDROID-DIFFERENCES.md); Android's
// tile colour matrix (darkTiles) has no counterpart and isn't ported.

public enum MapStyle {
    /// app_settings key: "dark" or "light" once picked; absent while the maps follow the app's theme.
    public static let KEY = "map_style"
    public static let DARK = "dark", LIGHT = "light"

    /// Whether the stored value is a pick (dark or light) rather than following the theme.
    public static func picked(_ stored: String?) -> Bool { stored == DARK || stored == LIGHT }

    /// Whether the maps draw dark: the pick when there is one, else the app's theme.
    public static func dark(_ stored: String?, darkTheme: Bool) -> Bool {
        if stored == DARK { return true }
        if stored == LIGHT { return false }
        return darkTheme
    }

    /// The value a flip saves: the other of what the maps show now, so a pick is kept from then on.
    public static func flipped(_ stored: String?, darkTheme: Bool) -> String { dark(stored, darkTheme: darkTheme) ? LIGHT : DARK }

    /// The value a switch set to dark (or not) saves: always a pick.
    public static func pick(_ dark: Bool) -> String { dark ? DARK : LIGHT }

    /// Whether the style switch shows: only while an online map is on (the ride maps', or for Map settings also the
    /// Just back card's).
    public static func shown(rideMaps: Bool, card: Bool) -> Bool { rideMaps || card }

    /// Whether the ride maps' Basemap and Dark map switches share their row: both whole labels fit the halves the row
    /// gives them. width is the row's inner width, gap the margin before Dark map and inset the one after it, basemap
    /// and style each switch's width with its whole label on one line (points).
    public static func beside(width: Int, gap: Int, inset: Int, basemap: Int, style: Int) -> Bool {
        let half = (width - gap - inset) / 2
        return basemap <= half && style <= half
    }
}
