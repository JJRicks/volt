// The online map's words (MapPreferences, MapStyleControls, MoreScreen's Map settings and Online map rows): the catalog
// under Android's keys, Apple's name and the consent's message under the iPhone's own (ios/Text/strings_ios.xml).

import Foundation
import VoltKit

extension L {
    static var mapsBasemap: String { TextCatalog.string("maps_basemap") }
    static var mapsJustBack: String { TextCatalog.string("maps_just_back_switch") }
    static var mapsDarkMap: String { TextCatalog.string("maps_dark_map") }
    static var mapsOnlineMap: String { TextCatalog.string("maps_online_map") }
    static var mapsSettingsTitle: String { TextCatalog.string("maps_settings_title") }
    static var mapsConsentTitle: String { TextCatalog.string("maps_consent_title") }
    static var mapsConsentEnable: String { TextCatalog.string("maps_consent_enable") }
    static var mapsTilesOffline: String { TextCatalog.string("maps_tiles_offline") }
    static var mapsTilesUnavailable: String { TextCatalog.string("maps_tiles_unavailable") }
    static var mapsRow: String { TextCatalog.string("more_prefs_map") }
    static var mapsLastRide: String { TextCatalog.string("more_prefs_map_last_ride") }
    static var aboutOnlineMap: String { TextCatalog.string("more_about_online_map") }
}
