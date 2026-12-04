// The ride map's words (RidesScreen's mapPanel, expandMap, mapSkeleton, routeNotice and LegendView): the catalog under
// Android's keys. The map's own drawn words (markers, popup, scale, legend) come from VoltKit's RouteMapText.

import Foundation
import VoltKit

extension L {
    static var routeMapTitle: String { TextCatalog.string("rides_route") }
    static var routeMapZoomIn: String { TextCatalog.string("rides_map_zoom_in") }
    static var routeMapZoomOut: String { TextCatalog.string("rides_map_zoom_out") }
    static var routeMapExpand: String { TextCatalog.string("rides_map_expand") }
    static var routeMapFit: String { TextCatalog.string("rides_map_fit") }
    static var routeMapCloseExpanded: String { TextCatalog.string("rides_map_close_expanded") }
    static var routeMapControlsDescription: String { TextCatalog.string("rides_map_controls_description") }
    static var routeMapLoading: String { TextCatalog.string("rides_route_loading") }
    static var routeUnavailable: String { TextCatalog.string("rides_route_unavailable") }
    static var routePhoneFiles: String { TextCatalog.string("rides_phone_files") }
    static var routePhoneFilesDescription: String { TextCatalog.string("rides_phone_files_description") }
    static var routeSelectionDescription: String { TextCatalog.string("rides_route_selection_description") }
    static var routeColor: String { TextCatalog.string("rides_route_color") }
    static var routeLegendMissing: String { TextCatalog.string("rides_legend_missing") }
    static var routeLegendPowerTitle: String { TextCatalog.string("rides_legend_title_power") }
    /// The Route color choices, in RouteMapModel.metrics' order.
    static var routeColorChoices: [String] {
        ["rides_route_color_power", "rides_route_color_speed", "rides_route_color_grade", "rides_route_color_accel",
         "rides_route_color_elevation"].map { TextCatalog.string($0) }
    }
    static func selectorChoice(_ title: String, _ choice: String) -> String { TextCatalog.string("ui_selector_choice", title, choice) }
}
