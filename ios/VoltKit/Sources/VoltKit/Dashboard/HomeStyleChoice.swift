// Settings › Home style's Clean / Widgets choice, under Android's keys (HomeStyle.java): app_settings "home_style"
// ("clean" or "widgets"), "home_style_chosen" (the owner picked it) and "home_style_origin" ("install" or "update").
// Android reads an absent style as Widgets and lets its seed (or setup's pick) store Clean on a new installation. The
// iPhone has no earlier Volt and no style step in setup, so every iPhone installation is Android's "install" origin:
// an absent style reads Clean unless an "update" origin came with a restore, exactly as Android's seed decides for an
// install origin (HomeStyle.reseed). A stored style, picked here or restored from Android, is read as Android reads it.

import Foundation

public enum HomeStyleChoice {
    public static let key = "home_style", chosenKey = "home_style_chosen", originKey = "home_style_origin"
    public static let clean = "clean", widgets = "widgets"
    public static let originInstall = "install", originUpdate = "update"

    /// Whether Home is Widgets Home: a stored style as Android reads it (only "clean" is Clean); none stored, Android's
    /// seed for this installation's origin (no origin: a new installation, Clean).
    public static func isWidgets(stored: String?, origin: String?) -> Bool {
        if let stored { return stored != clean }
        return origin == originUpdate
    }

    /// HomeStyle.pickedOrigin(storedOrigin, styleStored): the origin an explicit pick records.
    public static func pickedOrigin(_ storedOrigin: String?, styleStored: Bool) -> String {
        if storedOrigin == originInstall || storedOrigin == originUpdate { return storedOrigin! }
        return styleStored ? originUpdate : originInstall
    }

    /// What a pick stores: the style, chosen, and the origin (never rewriting a known one).
    public static func pick(widgets: Bool, storedStyle: String?, storedOrigin: String?) -> [(String, String?)] {
        [(key, widgets ? Self.widgets : clean), (originKey, pickedOrigin(storedOrigin, styleStored: storedStyle != nil))]
    }
}
