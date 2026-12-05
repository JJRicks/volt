// Data's tabs' words (StatsScreen, StatsCharts, StatsWindowPicker, LiveStatsTitle), under Android's keys.
import Foundation
import VoltKit

extension L {
    private static func s(_ key: String, _ args: TextArgument...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map(\.textArg))
    }

    static var statsSections: String { s("stats_sections_description") }
    static func statsTab(_ section: String) -> String {
        switch section {
        case "Readings": return s("stats_tab_readings")
        case "Charts": return s("stats_tab_charts")
        case "Diagnostics": return s("stats_tab_diagnostics")
        default: return s("stats_tab_overview")
        }
    }
    static var statsLiveConnected: String { s("ui_live_stats_connected") }
    static var statsLiveDisconnected: String { s("ui_live_stats_disconnected") }
    /// StatsScreen.readingLabel: a known UT5 MAX drive mode.
    static var statsDriveMode: String { s("stats_drive_mode") }
    static var statsOverviewWaiting: String { s("stats_overview_waiting") }
    static var statsFavouritesTitle: String { s("stats_favourites_title") }
    static var statsFavouritesReorder: String { s("stats_favourites_reorder") }
    static var statsFavouritesReorderDescription: String { s("stats_favourites_reorder_description") }
    static var statsFavouritesEmptyHint: String { s("stats_favourites_empty_hint") }
    static func statsFavouriteAdd(_ name: String) -> String { s("stats_favourite_add", name) }
    static func statsFavouriteRemove(_ name: String) -> String { s("stats_favourite_remove", name) }
    static var statsFavouriteOn: String { s("stats_favourite_on") }
    static var statsFavouriteOff: String { s("stats_favourite_off") }
    static func statsOrderChart(_ name: String) -> String { s("stats_order_chart", name) }
    static func statsOrderChartSaid(_ name: String) -> String { s("stats_order_chart_said", name) }
    static func statsOrderReadingSaid(_ name: String) -> String { s("stats_order_reading_said", name) }
    static var statsHealthChip: String { s("stats_health_chip") }
    static var statsAgeLive: String { s("stats_age_live") }
    static var statsAgeNotSupplied: String { s("stats_age_not_supplied") }
    static func statsRowDescription(_ name: String, _ value: String, _ age: String) -> String { s("stats_row_description", name, value, age) }
    static var statsScooterRange: String { s("stats_scooter_range") }
    static var commonNotReported: String { s("common_not_reported") }
    static var commonClose: String { s("common_close") }
    static var statsDetailAddFavourite: String { s("stats_detail_add_favourite") }
    static var statsDetailRemoveFavourite: String { s("stats_detail_remove_favourite") }
    static func statsDetailLive(_ value: String) -> String { s("stats_detail_live", value) }
    static func statsDetailLiveWhen(_ value: String, _ when: String) -> String { s("stats_detail_live_when", value, when) }
    static func statsDetailSeen(_ value: String) -> String { s("stats_detail_seen", value) }
    static func statsDetailSeenWhen(_ value: String, _ when: String) -> String { s("stats_detail_seen_when", value, when) }
    static func statsDetailRawLive(_ value: String) -> String { s("stats_detail_raw_live", value) }
    static func statsDetailRawLiveWhen(_ value: String, _ when: String) -> String { s("stats_detail_raw_live_when", value, when) }
    static func statsDetailRawSeen(_ value: String) -> String { s("stats_detail_raw_seen", value) }
    static func statsDetailRawSeenWhen(_ value: String, _ when: String) -> String { s("stats_detail_raw_seen_when", value, when) }
    static var statsDetailHealthNote: String { s("stats_detail_health_note") }
    static var statsDetailEnergyNote: String { s("stats_detail_energy_note") }
    static var statsSearchHint: String { s("stats_search_hint") }
    static var statsReadingsSearchDescription: String { s("stats_readings_search_description") }
    static var statsReadingsNoMatches: String { s("stats_readings_no_matches") }
    static func statsReadingsCount(_ n: Int) -> String { TextCatalog.plural("stats_readings_count", n, n) }

    // Charts
    static var statsChartsSearchDescription: String { s("stats_charts_search_description") }
    static var statsChartsEmpty: String { s("stats_charts_empty") }
    static var statsChartsNoMatches: String { s("stats_charts_no_matches") }
    static func statsChartsCount(_ n: Int) -> String { TextCatalog.plural("stats_charts_count", n, n) }
    static func statsChartFavouriteAdd(_ name: String) -> String { s("stats_chart_favourite_add", name) }
    static func statsChartFavouriteRemove(_ name: String) -> String { s("stats_chart_favourite_remove", name) }
    static func statsChartExpand(_ name: String) -> String { s("stats_chart_expand", name) }
    static var statsChartClose: String { s("stats_chart_close") }
    static var statsChartLoading: String { s("stats_chart_loading") }
    static var statsChartNoData: String { s("stats_chart_no_data") }
    static func statsChartGroupState(_ group: String, open: Bool) -> String {
        s("stats_chart_group_state", group, open ? s("stats_chart_group_expanded_said") : s("stats_chart_group_collapsed_said"))
    }
    static func statsGroupReadings(_ group: String) -> String { s("stats_group_readings", group) }
    static var statsStateExpanded: String { s("stats_state_expanded") }
    static var statsStateCollapsed: String { s("stats_state_collapsed") }
    static var statsWindowTitle: String { s("ui_stats_window_title") }
    static func statsWindowDescription(_ label: String) -> String { s("ui_stats_window_description", label) }
    static func statsWindowChoice(_ label: String) -> String { s("ui_stats_window_choice", label) }
    static var statsWindowClose: String { s("ui_stats_window_close") }
    static var chartEmpty: String { s("ui_chart_empty") }
    static func chartDescription(_ count: Int, _ unit: String, _ low: String, _ high: String) -> String {
        TextCatalog.plural("ui_chart_description", count, unit, count, low, high)
    }
    static func chartPointDescription(_ value: String, _ unit: String, _ time: String) -> String { s("ui_chart_point_description", value, unit, time) }

    // Diagnostics
    static var statsDiagnosticsTitle: String { s("stats_diagnostics_title") }
    static var statsDiagnosticsRefresh: String { s("stats_diagnostics_refresh") }
    static var statsDiagnosticsRefreshDescription: String { s("stats_diagnostics_refresh_description") }
    static var statsDiagnosticsRefreshing: String { s("stats_diagnostics_refreshing") }
    static var statsDiagnosticsExport: String { s("stats_diagnostics_export") }
    static var statsDiagnosticsExportDescription: String { s("stats_diagnostics_export_description") }
    static var statsDiagnosticsPrivacy: String { s("stats_diagnostics_privacy") }
    static var statsDiagnosticsDevice: String { s("stats_diagnostics_device") }
    static var statsDiagnosticsEvents: String { s("stats_diagnostics_events") }
    static var statsDiagnosticsPayloads: String { s("stats_diagnostics_payloads") }
    static var statsNoneYet: String { s("stats_none_yet") }
    static func statsEventDescription(_ text: String, _ time: String) -> String { s("stats_event_description", text, time) }
}
