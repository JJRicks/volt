// Service (Android's HubPages.SERVICE, HubSubjects.service): its rows, off Home: Maintenance reminders, with its value
// ("Off", "2 due", "3 reminders") and the due dot, Diagnostics & connection activity (a link to Data's Diagnostics
// section), then Compatibility test and Issue reports. Android's last row, Experimental controls, opens a page the iPhone
// doesn't have yet, so it is left out (work/ios-port/service-STATE.md lists it).

import SwiftUI
import VoltKit

extension AppModel {
    /// Android's ScooterService.maintenanceScope(): the active scooter, or its simulation scope while one runs.
    var maintenanceScope: String {
        let simulating = connection?.isSimulated == true && connection?.phase != .closed
        return MaintenanceBook.scope(active: activeScooter?.id, simulating: simulating)
    }
}

struct ServiceView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { ServiceList(book: model.maintenance, scope: model.maintenanceScope) }
}

private struct ServiceList: View {
    @ObservedObject var book: MaintenanceBook
    let scope: String

    var body: some View {
        let summary: MaintenanceView.Summary? = book.summary(scope)
        let value: String = summary.map { MaintenanceView.rowValue($0) } ?? ""
        VoltPage(title: L.service, page: HubPages.service) {
            SettingsGroup {
                ServiceRow(title: L.maintenanceTitle, symbol: "gearshape", value: value, dot: summary?.dot == true,
                           route: .maintenance)
                ServiceDiagnosticsRow()
                ServiceRow(title: L.compatTitle, symbol: "checkmark", value: "", dot: false, route: .compatibility)
                ServiceRow(title: L.serviceReports, symbol: "square.and.arrow.up", value: "", dot: false, route: .reports)
            }
        }
    }
}

/// HubListScreen's row: the icon square and the title, the value as a caption under the title (wrapping, never
/// shrunk), the orange due dot and the chevron.
struct ServiceRow: View {
    let title: String
    let symbol: String
    let value: String
    let dot: Bool
    let route: Route

    var body: some View {
        NavigationLink(value: route) {
            ServiceLinkLabel(symbol: symbol, title: title, value: value, dot: dot)
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("service-row-" + (route.page.split(separator: ".").last.map(String.init) ?? route.page))
    }
}

/// HubSubjects' DIAGNOSTICS row: a link, not a page. Data is the one home of diagnostics and connection activity, so it
/// opens Data on its Diagnostics section (MainActivity.openDiagnostics).
struct ServiceDiagnosticsRow: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        Button { ServiceDiagnosticsRow.open(model.settings, router) } label: {
            ServiceLinkLabel(symbol: "chart.xyaxis.line", title: L.serviceDiagnostics, value: "", dot: false)
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("service-row-diagnostics")
    }

    /// MainActivity.openDiagnostics: a deliberate shortcut wins over Data's expired return, so the away clock is judged
    /// and cleared first (expireStatsSection(true), markStatsActive) and Diagnostics stored after it; then Data opens
    /// above Service (HubNav.open: a Data already in the stack closes the pages above it instead, and shows from its top).
    static func open(_ settings: UserDefaults, _ router: Router) {
        DataChoices.expireSection(settings, retainActive: true)
        DataChoices.markActive(settings)
        _ = Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.statsSection, StatsKeys.diagnostics)
        if let at = router.path.firstIndex(of: .moreReadings) {
            // Android resets Data's scroll first (scrollPositions.put(DATA, 0)): the Data brought back shows its top.
            PageTop.shared.ask(HubPages.data)
            router.path.removeSubrange((at + 1)...)
        } else {
            router.path.append(.moreReadings)
        }
    }
}

extension L {
    /// HubText.diagnosticsRow.
    static var serviceDiagnostics: String { TextCatalog.string("hub_page_service_diagnostics") }
}

/// A link's icon, words, dot and chevron. At the accessibility sizes the icon, dot and chevron go on a line of their
/// own above the words, so the title gets the row's whole width and no word breaks.
struct ServiceLinkLabel: View {
    let symbol: String
    let title: String
    let value: String
    let dot: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    VoltIconSquare(symbol: symbol)
                    Spacer(minLength: 8)
                    marks
                }
                words
            }
        } else {
            HStack(spacing: VoltMetrics.rowIconGap) {
                VoltIconSquare(symbol: symbol)
                words
                Spacer(minLength: 8)
                marks
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(VoltType.rowTitle.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if !value.isEmpty {
                Text(value)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var marks: some View {
        if dot {
            Circle().fill(ServicePalette.orange).frame(width: 8, height: 8).accessibilityHidden(true)
        }
        Image(systemName: "chevron.right")
            .voltSymbol(13, weight: .semibold)
            .foregroundStyle(VoltPalette.muted)
            .accessibilityHidden(true)
    }
}

/// Android's Ui.orange (due and soon), which the iPhone's palette doesn't carry yet.
enum ServicePalette {
    static let orange = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0xE8 / 255.0, green: 0xA2 / 255.0, blue: 0x3A / 255.0, alpha: 1)
        : UIColor(red: 0xA8 / 255.0, green: 0x65 / 255.0, blue: 0x0F / 255.0, alpha: 1) })
}

/// Home's Service tile (Android's Service subject row on Clean Home): the name, Android's one-line summary (HubSubjects:
/// "Off", "No checks due", or the Service row's own value while something is due or soon) and the orange dot while due.
struct ServiceHomeTile: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { ServiceHomeTileBody(book: model.maintenance, scope: model.maintenanceScope) }
}

private struct ServiceHomeTileBody: View {
    @ObservedObject var book: MaintenanceBook
    let scope: String

    var body: some View {
        let summary: MaintenanceView.Summary? = book.summary(scope)
        NavigationLink(value: Route.service) {
            VoltTile(padding: 0) {
                ServiceLinkLabel(symbol: "wrench.and.screwdriver", title: L.service,
                                 value: summary.map(ServiceHomeTileSummary.line) ?? "", dot: summary?.dot == true)
                .padding(.horizontal, VoltMetrics.cardPadding)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home-service")
    }

}

enum ServiceHomeTileSummary {
    /// HubSubjects.summary(SERVICE): off, due or soon show the Service row's value; none due "No checks due".
    static func line(_ s: MaintenanceView.Summary) -> String {
        s.on && s.due == 0 && s.soon == 0 ? TextCatalog.string("hub_summary_service_clear") : MaintenanceView.rowValue(s)
    }
}
