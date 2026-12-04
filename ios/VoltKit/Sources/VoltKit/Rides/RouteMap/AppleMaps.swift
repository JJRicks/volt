// The iPhone's online map (IOS-ANDROID-DIFFERENCES.md, Maps): Apple's maps (MapKit) where Android uses OpenStreetMap or
// USGS tiles, with the same opt-in. The iPhone keeps its own two settings and never writes Android's map keys:
//
// - ios_map_apple_enabled: the ride maps' basemap (Android's map_basemap_enabled).
// - ios_map_apple_explained: the rider agreed to Apple's maps (Android's map_basemap_explained, which agreed to OSM or
//   USGS, never Apple).
//
// So an Android backup restored here (its map keys carried untouched) shows the online map off until the rider agrees
// to Apple, and an iPhone backup restored on Android brings Android only what Android had. The Just back card's own
// switch (just_back_basemap) and the style (map_style) mean the same on both phones and are shared. Nothing loads
// Apple's maps unless the rider's switch is on and the consent recorded.

public enum AppleMaps {
    public static let enabledKey = "ios_map_apple_enabled"
    public static let explainedKey = "ios_map_apple_explained"
    /// Android's switch for the Just back card's basemap, shared (JustBackBasemap.KEY).
    public static let cardKey = "just_back_basemap"

    /// Whether the ride maps draw Apple's map: their switch on and the consent recorded.
    public static func rideMapsOn(enabled: Bool, explained: Bool) -> Bool { enabled && explained }

    /// Whether the Just back card draws Apple's map: its own switch on and the consent recorded.
    public static func cardOn(card: Bool, explained: Bool) -> Bool { card && explained }

    /// What turning a map's switch on does.
    public enum TurnOn: Equatable, Sendable {
        /// On at once: the consent is recorded.
        case on
        /// The consent step first; nothing loads, and the switch shows off, until the rider approves.
        case ask
    }

    public static func turnOn(explained: Bool) -> TurnOn { explained ? .on : .ask }

    /// Map settings' Online map selector: 0 Off, 1 Apple Maps (Android's [Off, OSM, USGS, Custom]).
    public static func choice(rideMapsOn: Bool) -> Int { rideMapsOn ? 1 : 0 }

    /// The provider's name ("Apple Maps"): the consent's provider line, the selector's choice, the rows' summary.
    public static var providerName: String { TextCatalog.string("ios_maps_source_apple") }

    /// The consent's message, naming Apple where Android's names the provider.
    public static var consentMessage: String { TextCatalog.string("ios_maps_consent_message") }

    /// JustBackBasemap.summary: the online map's one-line summary (Recording settings' Map settings, About's Online
    /// map): off when neither map is on; the provider when the ride maps' is; the provider and where when only the Just
    /// back card's is ("Apple Maps · Last ride").
    public static func summary(rideMaps: Bool, card: Bool, provider: String, off: String, home: String) -> String {
        if rideMaps { return provider }
        return card ? provider + " · " + home : off
    }
}

/// The online map's settings as the app reads and writes them (Android's MapPreferences, for the parts the iPhone has):
/// the iPhone's own switch and consent, the shared Just back switch and style. Writes only those four keys; Android's
/// map keys (map_basemap_*, map_tile_*) are never touched, so they travel through backups as they came.
public final class AppleMapSettings {
    public let prefs: Prefs

    public init(_ storage: PrefStorage) { prefs = Prefs(storage) }

    public var enabled: Bool { prefs.get(PrefsRegistry.IPhone.mapAppleEnabled) ?? false }
    public var explained: Bool { prefs.get(PrefsRegistry.IPhone.mapAppleExplained) ?? false }
    public var card: Bool { prefs.get(PrefsRegistry.App.justBackBasemap) ?? false }
    /// map_style as stored (nil while never picked).
    public var style: String? { prefs.stored(PrefsRegistry.App.mapStyle) }

    /// Whether the ride maps draw Apple's map now.
    public var rideMapsOn: Bool { AppleMaps.rideMapsOn(enabled: enabled, explained: explained) }
    /// Whether the Just back card draws Apple's map now.
    public var cardOn: Bool { AppleMaps.cardOn(card: card, explained: explained) }

    /// Whether the maps draw dark in the given theme.
    public func dark(darkTheme: Bool) -> Bool { MapStyle.dark(style, darkTheme: darkTheme) }

    /// The ride maps' switch (the Basemap toggle, Map settings' Online map): off at once; on at once when the consent is
    /// recorded, else .ask with nothing written (the switch stays off until approve).
    @discardableResult
    public func setRideMaps(_ on: Bool) -> AppleMaps.TurnOn? {
        guard on else { prefs.set(PrefsRegistry.IPhone.mapAppleEnabled, false); return nil }
        let step = AppleMaps.turnOn(explained: explained)
        if step == .on { prefs.set(PrefsRegistry.IPhone.mapAppleEnabled, true) }
        return step
    }

    /// The consent step approved for the ride maps' switch: it and the consent on.
    public func approveRideMaps() {
        prefs.set(PrefsRegistry.IPhone.mapAppleExplained, true)
        prefs.set(PrefsRegistry.IPhone.mapAppleEnabled, true)
    }

    /// The Dark map switch: always a pick.
    public func setDark(_ dark: Bool) { prefs.set(PrefsRegistry.App.mapStyle, MapStyle.pick(dark)) }
}
