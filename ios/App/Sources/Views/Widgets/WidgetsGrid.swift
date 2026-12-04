// Widgets Home's grid (DashboardScreen's Grid): the scooter's dashboard (DashboardConfig) laid out at the column count
// Android picks for this width, each card measured as Android measures it. Columns: the stored choice (0 is Adaptive:
// a column per 150 pt, one to four), at most what the width allows (DashboardLayout.maximumColumns); a column is the
// width plus the 10 pt gap over the columns, a row 64 pt grown with text; a card spans its cells less the gap. The
// layout adapts to the measured width and text (DashboardConfig.layout with widths) without changing what's stored.

import SwiftUI
import UIKit
import VoltKit

struct WidgetsGrid: View {
    let config: DashboardConfig
    let state: DashboardState
    @ObservedObject var connection: ScooterConnection
    let actions: WidgetActions
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    static let gap: CGFloat = 10

    /// Volt's text size on top of the iPhone's (Android's ui.textScale × fontScale).
    static func textScale(_ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits) * VoltTextScale.factor(for: .body)
    }

    /// The column count for a width (pt): Adaptive (0) or the stored choice within the width's maximum.
    static func columns(requested: Int, width: CGFloat) -> Int {
        if requested <= 0 { return max(1, min(4, Int(width / 150))) }
        return max(1, min(requested, DashboardLayout.maximumColumns(Float(width))))
    }

    var body: some View {
        let scale = WidgetsGrid.textScale(typeSize)
        let requested = max(0, config.columnPreference())
        let columns = WidgetsGrid.columns(requested: requested, width: width)
        let cells: [DashboardLayout.Cell] = width > 0
            ? config.layout(columns, nil, availableWidthDp: Float(width), gapDp: Float(WidgetsGrid.gap), textScale: Float(scale)) : []
        let columnWidth: CGFloat = max(1, (width + WidgetsGrid.gap) / CGFloat(columns))
        let rowHeight: CGFloat = 64 * max(1, scale)
        let rows: Int = cells.map { $0.y + $0.h }.max() ?? 0
        let byId: [String: DashboardConfig.Widget] = Dictionary(config.widgets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(cells, id: \.id) { cell in
                if let widget = byId[cell.id] {
                    let frame = WidgetsGrid.frame(cell, columnWidth: columnWidth, rowHeight: rowHeight)
                    WidgetCard(widget: widget, state: state, connection: connection, actions: actions, size: frame.size)
                        .frame(width: frame.width, height: frame.height)
                        // Placed by alignment, so the card's own frame is where it shows (scrollTo finds it there).
                        .alignmentGuide(.leading) { _ in -frame.minX }
                        .alignmentGuide(.top) { _ in -frame.minY }
                        .id("widget-type-" + widget.type)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: max(100, (CGFloat(rows) * rowHeight).rounded()), alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityIdentifier("widgets-grid")
    }

    /// A card's frame: its cells, rounded at both edges as Android rounds them, less the gap.
    static func frame(_ cell: DashboardLayout.Cell, columnWidth: CGFloat, rowHeight: CGFloat) -> CGRect {
        let left = (CGFloat(cell.x) * columnWidth).rounded()
        let right = (CGFloat(cell.x + cell.w) * columnWidth).rounded()
        let top = (CGFloat(cell.y) * rowHeight).rounded()
        let height = (CGFloat(cell.h) * rowHeight).rounded() - gap
        return CGRect(x: left, y: top, width: max(1, right - left - gap), height: max(1, height))
    }
}

/// What a card can do on Home (the dashboard's DashboardActions).
struct WidgetActions {
    /// MainActivity.toggleManualCharge: no scooter says connect; a blocked schedule says why; else the schedule flips.
    static func toggleManualCharge(_ hub: ChargeScheduleHub, say: (String) -> Void) {
        guard let v = hub.view else { say(L.scheduleConnectYourScooter); return }
        if let blocked = v.manualBlockedReason { if let text = ChargeScheduleText.shown(blocked) { say(text) }; return }
        hub.setManual(!v.manualEnabled)
    }

    var lock: (Bool) -> Void = { _ in }
    var connect: (() -> Void)? = nil
    var connectTitle: String = L.connect
    var cancel: (() -> Void)? = nil
    var quick: (String) -> Void = { _ in }
    var record: () -> Void = {}
    var open: (Route) -> Void = { _ in }
    /// A ride records (the recorder's card and its tint) and its clock ("4:05"), if one is known.
    var recording = false
    var recordingClock: String? = nil
    /// The scooter Home shows (its photo).
    var descriptor: DeviceDescriptor? = nil
}
