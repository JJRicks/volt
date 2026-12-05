// Widgets Home's Charging card (DashboardScreen.buildCharging and refreshCharging): two InfoTiles, Charging power and
// the charge time, side by side from 280 pt times the text size, one above the other below. Charging power is green
// when known and takes its compact name in a narrow tile; the time steps down chargeTimeLabels' widget names, shows
// Low current's tag beside (or under) the dash, and is drawn muted when it's a state. A long press on either tile shows
// what VoiceOver reads: its name, value and, for the time, the estimate's status.

import SwiftUI
import UIKit
import VoltKit

struct ChargingWidget: View {
    let state: DashboardState
    let readings: WidgetReadings
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        let card: ChargingTiles = readings.connection.chargingCard
        let scale: CGFloat = WidgetsGrid.textScale(typeSize)
        WidgetInfoTiles(columns: WidgetInfoTilesLayout.columns(width: width, textScale: scale)) {
            WidgetInfoCell(icon: "bolt", rungs: [ChargingText.chargingPower, ChargingText.chargingPower, ChargingText.chargingPowerCompact],
                           values: [card.watts ?? L.noReading], ink: card.watts == nil ? VoltPalette.muted : VoltPalette.ok,
                           tag: nil, spoken: card.powerSpoken)
            WidgetInfoCell(icon: "clock", rungs: card.time.labels, values: card.time.valueRungs,
                           ink: card.time.muted ? VoltPalette.muted : VoltPalette.text, tag: card.time.tag, spoken: card.timeSpoken)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityIdentifier("widget-charging")
    }
}

/// InfoTiles' column rule: two columns from 280 pt times the text size, else one.
enum WidgetInfoTilesLayout {
    static func columns(width: CGFloat, textScale: CGFloat) -> Int { width >= 280 * textScale ? 2 : 1 }
}

/// InfoTiles: the tiles in its columns, 8 pt apart.
struct WidgetInfoTiles<Content: View>: View {
    let columns: Int
    @ViewBuilder let content: Content

    var body: some View {
        if columns >= 2 {
            HStack(alignment: .top, spacing: 8) { content }
        } else {
            VStack(spacing: 8) { content }
        }
    }
}

/// InfoCell (InfoFace on the raised colour): the icon and the name's ladder over a bold value, with an optional state
/// tag. Below ChargingFit's narrow width the icon goes and the inset halves.
struct WidgetInfoCell: View {
    let icon: String
    /// The name's ladder: full, short, compact.
    let rungs: [String]
    /// The value's ladder, full first (a time's narrow form).
    let values: [String]
    let ink: Color
    let tag: String?
    /// What VoiceOver reads, and the long-press tooltip.
    let spoken: String
    /// InfoTiles.fitHeight: rows taller than the card drop the value's 48 pt touch-size minimum (they are readings,
    /// not targets).
    var tight = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 0

    /// ChargingFit.tile for a Widgets tile this wide.
    static func fit(width: CGFloat, textScale: CGFloat) -> ChargingFit.Tile {
        ChargingFit.tile(clean: false, Float(width), Float(textScale))
    }

    var body: some View {
        let scale: CGFloat = WidgetsGrid.textScale(typeSize)
        let fit = WidgetInfoCell.fit(width: width, textScale: scale)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if fit.icon { WidgetGlyph(key: icon, size: 15).foregroundStyle(VoltPalette.muted) }
                caption(iconBeside: fit.icon)
            }
            valueLine(scale)
        }
        .padding(.horizontal, CGFloat(fit.insetDp)).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .widgetTooltip(spoken)
    }

    /// DashboardCaption (#891 r1 F03): each name on one line, then on two broken between words, then the shorter one;
    /// past the last, the icon alone (the 18 pt fallback, or nothing where the tile's own icon already shows beside it).
    /// Never a cut word.
    private func caption(iconBeside: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, rung in
                Text(rung).lineLimit(1).fixedSize()
                WordWrapText(text: rung, lines: 2)
            }
            if iconBeside { Color.clear.frame(width: 0, height: 0) } else { WidgetGlyph(key: icon, size: 18) }
        }
        .font(VoltTypeSpec(.regular, 12, .subheadline).font)
        .foregroundStyle(VoltPalette.muted)
    }

    /// The value (FittedValue 12–26, one line, the first rung that fits at its size) and the tag: beside it where a time
    /// keeps ~96 pt (or a dash fits whole), else under it (InfoCell.tagLine).
    @ViewBuilder private func valueLine(_ scale: CGFloat) -> some View {
        if let tag {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { value.frame(minWidth: values.first.map { $0.count <= 2 } == true ? nil : 96 * scale, alignment: .leading); chip(tag) }
                VStack(alignment: .leading, spacing: 4) { value; chip(tag) }
            }
            .frame(minHeight: tight ? 0 : 48 * scale, alignment: .leading)
        } else {
            value.frame(minHeight: tight ? 0 : 48 * scale, alignment: .leading)
        }
    }

    /// FittedValue: the first rung whole at 26; else the last one smaller, down to 12, on one line; at that floor it
    /// wraps between words (never inside one, as Android's floor wraps rather than cut).
    private var value: some View {
        let last = values.last ?? ""
        let floor = VoltTypeSpec(.bold, 12, .title2).font
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, rung in Text(rung).lineLimit(1).fixedSize() }
            WordWrapLayout {
                Text(last).font(floor).lineLimit(1).fixedSize().hidden()
                Text(last).lineLimit(1).minimumScaleFactor(12.0 / 26)
            }
            WordWrapText(text: last).font(floor)
            Text(last).lineLimit(1).minimumScaleFactor(12.0 / 26)
        }
        .font(VoltTypeSpec(.bold, 26, .title2).font)
        .foregroundStyle(ink)
    }

    /// styleTag's warning pill: orange words on the orange tint (Low current).
    private func chip(_ text: String) -> some View {
        let orange = UIColor(hex: scheme == .dark ? 0xE8A23A : 0xA8650F)
        return Text(text).font(VoltTypeSpec(.medium, 11, .caption).font).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(Color(orange))
            .background(Capsule().fill(Color(orange).opacity((scheme == .dark ? 44.0 : 30.0) / 255)))
    }
}
