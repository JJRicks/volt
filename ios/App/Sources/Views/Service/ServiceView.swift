// Service (Android's HubPages.SERVICE, HubSubjects.service): its rows, off Home. The iPhone has only the first,
// Maintenance reminders, with its value ("Off", "2 due", "3 reminders") and the due dot. Android's other rows
// (Diagnostics & connection activity, Compatibility test, Issue reports, Experimental controls) open pages the iPhone
// doesn't have yet, so they are left out (work/ios-port/service-STATE.md lists them).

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
        VoltPage(title: L.service) {
            SettingsGroup {
                ServiceRow(title: L.maintenanceTitle, symbol: "gearshape", value: value, dot: summary?.dot == true,
                           route: .maintenance)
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
            HStack(spacing: VoltMetrics.rowIconGap) {
                VoltIconSquare(symbol: symbol)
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
                Spacer(minLength: 8)
                if dot {
                    Circle().fill(ServicePalette.orange).frame(width: 8, height: 8).accessibilityHidden(true)
                }
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("service-row-maintenance")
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
                HStack(spacing: VoltMetrics.rowIconGap) {
                    VoltIconSquare(symbol: "wrench.and.screwdriver")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.service)
                            .font(VoltType.rowTitle.font)
                            .foregroundStyle(VoltPalette.text)
                        if let line = summary.map(ServiceHomeTileSummary.line) {
                            Text(line)
                                .font(VoltType.caption.font)
                                .foregroundStyle(VoltPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    if summary?.dot == true {
                        Circle().fill(ServicePalette.orange).frame(width: 8, height: 8).accessibilityHidden(true)
                    }
                    Image(systemName: "chevron.right")
                        .voltSymbol(13, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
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
