// Settings › Home style's Clean / Widgets choice, under Android's keys (HomeStyle.java): app_settings "home_style"
// ("clean" or "widgets"), "home_style_chosen" (the owner picked it) and "home_style_origin" ("install" or "update").
// Android reads an absent style as Widgets and lets its seed (or setup's pick) store Clean on a new installation. The
// iPhone has no earlier Volt, so every iPhone installation is Android's "install" origin: an absent style reads Clean
// unless an "update" origin came with a restore, exactly as Android's seed decides for an install origin
// (HomeStyle.reseed). A stored style, picked here, on setup's last step or restored from Android, is read as Android
// reads it.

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

    /// What the app stores at launch while no style is (HomeStyleChoice's seed; Android's HomeStyle.reseed, and a
    /// skipped setup's end for a new installation, which on the iPhone is the first launch, before setup). A known
    /// origin is never re-decided (install gives Clean, update Widgets); none at all is a new installation: Clean,
    /// unchosen, origin install, as Android stores for a new phone whose setup skipped the style. A stored style is left.
    /// So a restore meets the style and origin Android's restore rules expect (#745 review: pre-Hub restores).
    public static func seed(storedStyle: String?, storedOrigin: String?) -> [(String, String)] {
        guard storedStyle == nil else { return [] }
        if storedOrigin == originUpdate { return [(key, widgets)] }
        return [(key, clean), (originKey, originInstall)]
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

    /// HomeStyle.of: a stored value as a style (only "clean" is Clean; anything else, or none, Widgets).
    public static func of(_ stored: String?) -> String { stored == clean ? clean : widgets }

    /// HomeStyle.setupChoice: the style setup's last step shows. The one picked there (held until setup ends), else the
    /// current one on a rerun or when a style is already stored (an earlier owner's, restored during setup), else Clean.
    public static func setupChoice(pending: String?, rerun: Bool, stored: String?) -> String {
        if pending == clean || pending == widgets { return pending! }
        if rerun || stored != nil { return of(stored) }
        return clean
    }

    /// HomeStyle.PICKER_HALF_DP and PICKER_CHROME_DP: the narrowest half a card keeps beside the other, and the page's
    /// gutters and the gap between the cards.
    public static let pickerHalf = 128.0, pickerChrome = 42.0

    /// HomeStyle.pickerSideBySide: the picker's cards side by side while half the window less the gutters is at least
    /// pickerHalf points and the text is at most 1.5 times its size; else stacked, each drawing beside its name.
    public static func pickerSideBySide(width: Double, textScale: Double) -> Bool {
        let scale = textScale.isNaN ? 1 : textScale
        return (width - pickerChrome) / 2 >= pickerHalf && scale <= 1.5
    }
}

/// HomeStylePreview's sample readings, in the owner's units: the charge, range and odometer on the battery card, and
/// the power, temperature and battery health tiles on Widgets' drawing.
public struct HomeStylePreviewSamples: Equatable, Sendable {
    public let charge, range, odometer, power, temperature, health: String

    /// units: "mi", "km" or "dual" (anything but "km" draws miles, as Android's preview); temperature: "c" or "f".
    public init(units: String, temperature temperatureUnit: String) {
        let metric = units == "km"
        func percent(_ n: Int) -> String { TextCatalog.string("fmt_percent", String(n)) }
        charge = percent(82)
        range = UnitWords.quantity(String(metric ? 50 : 31), metric ? UnitWords.km : UnitWords.mi)
        odometer = UnitWords.quantity(RouteMapText.grouped(metric ? 2008 : 1248, 0), metric ? UnitWords.km : UnitWords.mi)
        power = UnitWords.quantity("412", TextCatalog.string("units_watt"))
        temperature = DisplayTemperature.format(31.0, temperatureUnit, decimals: 0)
        health = percent(96)
    }
}
