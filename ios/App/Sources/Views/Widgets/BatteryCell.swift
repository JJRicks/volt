// Widgets Home's Battery overview card (DashboardScreen "battery"), drawn as Android draws it: the BatteryCell, a
// rounded tank whose fill rises from the bottom to the level over a quiet diagonal texture, with the percentage and one
// line (the range "about 22 mi", or Charging) inside the fill when it has room, above it otherwise; under it the card's
// other readings (IconReadingStrip.READINGS), which give way to the charging strip while the scooter charges (charging
// power, time to full, battery temperature). The fill is orange under 15% unless charging, and muted for a last-known
// level; VoiceOver hears the cell's own sentence (dashboard_cell_*).

import SwiftUI
import VoltKit

/// The cell's words and colours, apart from the drawing so the tests check them.
enum BatteryCellLook {
    /// BatteryCell.set: a level outside 0-100 (or not a number) is not reported.
    static func level(_ percent: Double?) -> Double? {
        guard let percent, percent.isFinite, percent >= 0, percent <= 100 else { return nil }
        return percent
    }

    /// Java's Math.round: half up.
    static func rounded(_ percent: Double) -> Int { Int((percent + 0.5).rounded(.down)) }

    /// The line drawn under the percentage: Charging while charging, else the detail (the range), else none.
    static func line(charging: Bool, detail: String) -> String { charging ? TextCatalog.string("dashboard_charging") : detail }

    /// The fill turns orange under 15% while not charging.
    static func low(_ percent: Double?, charging: Bool) -> Bool { (level(percent).map { $0 < 15 } ?? false) && !charging }

    /// BatteryCell.describe: the level (or not reported), the detail line, charging, and "last seen" for a stale level.
    static func spoken(_ percent: Double?, detail: String, charging: Bool, live: Bool) -> String {
        guard let level = level(percent) else {
            if detail.isEmpty {
                switch (charging, live) {
                case (true, true): return TextCatalog.string("dashboard_cell_not_reported_charging")
                case (true, false): return TextCatalog.string("dashboard_cell_not_reported_charging_stale")
                case (false, true): return TextCatalog.string("dashboard_cell_not_reported")
                case (false, false): return TextCatalog.string("dashboard_cell_not_reported_stale")
                }
            }
            switch (charging, live) {
            case (true, true): return TextCatalog.string("dashboard_cell_not_reported_line_charging", detail)
            case (true, false): return TextCatalog.string("dashboard_cell_not_reported_line_charging_stale", detail)
            case (false, true): return TextCatalog.string("dashboard_cell_not_reported_line", detail)
            case (false, false): return TextCatalog.string("dashboard_cell_not_reported_line_stale", detail)
            }
        }
        let n = rounded(level), number = String(n)
        if detail.isEmpty {
            switch (charging, live) {
            case (true, true): return TextCatalog.plural("dashboard_cell_percent_charging_count", n, number)
            case (true, false): return TextCatalog.plural("dashboard_cell_percent_charging_stale_count", n, number)
            case (false, true): return TextCatalog.plural("dashboard_cell_percent_count", n, number)
            case (false, false): return TextCatalog.plural("dashboard_cell_percent_stale_count", n, number)
            }
        }
        switch (charging, live) {
        case (true, true): return TextCatalog.plural("dashboard_cell_percent_line_charging_count", n, number, detail)
        case (true, false): return TextCatalog.plural("dashboard_cell_percent_line_charging_stale_count", n, number, detail)
        case (false, true): return TextCatalog.plural("dashboard_cell_percent_line_count", n, number, detail)
        case (false, false): return TextCatalog.plural("dashboard_cell_percent_line_stale_count", n, number, detail)
        }
    }

    /// The language's percent template (fmt_percent) split around the number: "50" and "%" in English, "%" before it in
    /// Turkish, "50" and "%" with a space in French (the spaces are dropped; the drawing spaces them itself).
    static func percentParts(_ n: Int) -> (before: String, amount: String, unit: String) {
        let marker = "\u{E000}"
        let shaped = TextCatalog.string("fmt_percent", marker)
        guard let range = shaped.range(of: marker) else { return ("", String(n), "%") }
        let trim: (Substring) -> String = { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{00A0}\u{202F}"))) }
        return (trim(shaped[..<range.lowerBound]), String(n), trim(shaped[range.upperBound...]))
    }

    /// minimumContentHeight: a readable "100" with 12 pt of padding above and below, and the line and its gap when
    /// there is one; never under 48 pt.
    static func minimumHeight(textScale: CGFloat, hasLine: Bool) -> CGFloat {
        var height = 24 * textScale * 0.73 + 24
        if hasLine { height += 5 + 12 * textScale * 1.25 }
        return max(48, height.rounded(.up))
    }

    /// The words as wide as fits, ending in "…" when cut (TextUtils.ellipsize, TruncateAt.END).
    static func ellipsized(_ words: String, width: CGFloat, measure: (String) -> CGFloat) -> String {
        if measure(words) <= width { return words }
        var cut = words
        while !cut.isEmpty {
            cut.removeLast()
            let shown = cut.trimmingCharacters(in: .whitespaces) + "…"
            if measure(shown) <= width { return shown }
        }
        return "…"
    }

    /// Ui.java's colours (hex) for the cell, light or dark.
    struct Colors {
        let bg, surface, raised, accent, dim, orange, outline, text, muted: UInt32
        static func of(dark: Bool) -> Colors {
            dark ? Colors(bg: 0x111211, surface: 0x1F201E, raised: 0x2A2B28, accent: 0xE32B2F, dim: 0x878982, orange: 0xE8A23A,
                          outline: 0x3A3B37, text: 0xF4F5F0, muted: 0x9A9C95)
                : Colors(bg: 0xF3F3F0, surface: 0xFFFFFF, raised: 0xECECE8, accent: 0xD3252A, dim: 0x7A7C76, orange: 0xA8650F,
                         outline: 0xDADAD5, text: 0x161716, muted: 0x62645E)
        }
    }

    /// DashboardScreen.blend: each channel from `a` toward `b` by `amount`.
    static func blend(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            return UInt32((x + (y - x) * amount).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }

    /// The tank's track, fill, texture and border, and the text inside or above the fill.
    struct Paints: Equatable {
        let track, texture, fill, border: UInt32
        let inkInside, inkAbove: UInt32
    }

    static func paints(_ percent: Double?, charging: Bool, live: Bool, dark: Bool) -> Paints {
        let c = Colors.of(dark: dark)
        let knownLive = live && level(percent) != nil
        let track = knownLive ? blend(dark ? c.bg : c.surface, c.accent, dark ? 0.26 : 0.12) : c.raised
        let fill = !live ? blend(c.raised, c.dim, dark ? 0.45 : 0.6) : low(percent, charging: charging) ? c.orange : c.accent
        return Paints(track: track, texture: blend(track, knownLive ? c.accent : c.dim, 0.25), fill: fill,
                      border: knownLive ? blend(track, c.accent, 0.6) : c.outline,
                      inkInside: live ? 0xFFFFFF : (dark ? blend(c.muted, c.text, 0.45) : c.text),
                      inkAbove: live ? c.text : c.muted)
    }
}

/// BatteryCell's drawing.
struct BatteryCellView: View {
    let percent: Double?
    /// The range line ("about 22 mi"), or empty.
    let detail: String
    let charging: Bool
    let live: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let scale: CGFloat = max(0.5, WidgetsGrid.textScale(typeSize))
        let paints = BatteryCellLook.paints(percent, charging: charging, live: live, dark: scheme == .dark)
        Canvas { context, size in draw(&context, size, paints, scale) }
            .accessibilityElement()
            .accessibilityLabel(BatteryCellLook.spoken(percent, detail: detail, charging: charging, live: live))
    }

    private func color(_ hex: UInt32) -> Color { Color(UIColor(hex: hex)) }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ p: BatteryCellLook.Paints, _ scale: CGFloat) {
        let w = size.width, h = size.height, corner: CGFloat = 14, edge: CGFloat = 1
        guard w > 0, h > 0 else { return }
        let level = BatteryCellLook.level(percent)
        context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: corner), with: .color(color(p.track)))
        // Everything inside stays within one silhouette that ends at the border's centre line.
        let inner = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: edge / 2, dy: edge / 2),
                         cornerRadius: max(0, corner - edge / 2))
        var inside = context
        inside.clip(to: inner)
        // A quiet diagonal texture marks the unused capacity.
        var lines = Path()
        var x = -h
        while x < w { lines.move(to: CGPoint(x: x, y: h)); lines.addLine(to: CGPoint(x: x + h, y: 0)); x += 12 }
        inside.stroke(lines, with: .color(color(p.texture)), lineWidth: 1)
        let top: CGFloat = level.map { $0 > 0 ? h - h * CGFloat($0) / 100 : h } ?? h
        if top < h { inside.fill(Path(CGRect(x: 0, y: top, width: w, height: h - top)), with: .color(color(p.fill))) }
        context.stroke(inner, with: .color(color(p.border)), lineWidth: edge)
        drawText(&context, w: w, h: h, top: top, p, scale)
    }

    private func drawText(_ context: inout GraphicsContext, w: CGFloat, h: CGFloat, top: CGFloat, _ p: BatteryCellLook.Paints,
                          _ scale: CGFloat) {
        let level = BatteryCellLook.level(percent)
        let parts: (before: String, amount: String, unit: String) = level.map { BatteryCellLook.percentParts(BatteryCellLook.rounded($0)) }
            ?? (before: "", amount: L.noReading, unit: "")
        let line = BatteryCellLook.line(charging: charging, detail: detail)
        let pad: CGFloat = 12, available = max(1, w - 2 * pad)
        var amountSize = 34 * scale, unitSize = 17 * scale, lineSize = 12 * scale
        let bold = Saira.Weight.bold.rawValue
        func width(_ s: String, _ size: CGFloat) -> CGFloat {
            s.isEmpty ? 0 : context.resolve(Text(s).font(.custom(bold, fixedSize: size))).measure(in: CGSize(width: 10_000, height: 10_000)).width
        }
        let amountWidth = width(parts.amount, amountSize)
        let unitWidth = parts.unit.isEmpty ? 0 : width(parts.unit, unitSize) + 2
        let beforeWidth = parts.before.isEmpty ? 0 : width(parts.before, unitSize) + 2
        var fit = min(1, available / max(1, beforeWidth + amountWidth + unitWidth))
        // Keep the block inside short cells, too.
        fit = min(fit, (h - pad) / max(1, (amountSize + lineSize) * 1.1))
        amountSize *= fit
        unitSize *= fit
        lineSize = max(min(lineSize, 12 * scale * fit), min(10 * scale, lineSize))
        let capHeight = amountSize * 0.7
        let gap: CGFloat = line.isEmpty ? 0 : 5, lineHeight: CGFloat = line.isEmpty ? 0 : lineSize
        let block = capHeight + gap + lineHeight
        let fillHeight = h - top
        let fits = fillHeight >= block + 18
        let blockTop = fits ? top + (fillHeight - block) / 2 : max(pad, top - 10 - block)
        let ink = color(fits ? p.inkInside : p.inkAbove)
        let baseline = blockTop + capHeight
        let rtl = direction == .rightToLeft
        var x = rtl ? w - pad - (beforeWidth + amountWidth + unitWidth) * fit : pad
        func put(_ s: String, _ size: CGFloat, _ weight: String) {
            guard !s.isEmpty else { return }
            context.draw(context.resolve(Text(s).font(.custom(weight, fixedSize: size)).foregroundStyle(ink)),
                         at: CGPoint(x: x, y: baseline), anchor: UnitPoint(x: 0, y: 0.78))
        }
        if !parts.before.isEmpty { put(parts.before, unitSize, bold); x += beforeWidth * fit }
        put(parts.amount, amountSize, bold)
        x += (amountWidth + 2) * fit
        if !parts.unit.isEmpty { put(parts.unit, unitSize, bold) }
        if !line.isEmpty {
            let medium = Saira.Weight.medium.rawValue
            let shown = context.resolve(Text(BatteryCellLook.ellipsized(line, width: available) { s in
                context.resolve(Text(s).font(.custom(medium, fixedSize: lineSize))).measure(in: CGSize(width: 10_000, height: 100)).width
            }).font(.custom(medium, fixedSize: lineSize)).foregroundStyle(ink))
            context.draw(shown, at: CGPoint(x: rtl ? w - pad : pad, y: baseline + gap + lineHeight * 0.9),
                         anchor: UnitPoint(x: rtl ? 1 : 0, y: 0.78))
        }
    }
}

/// The readings under the cell (IconReadingStrip.READINGS): up to four columns of 62 pt (times the text size), four
/// in two rows rather than three and one; each an icon over its value, or icon and value side by side in one column.
struct BatteryReadingStrip: View {
    struct Cell: Identifiable {
        let id: String
        let icon: String
        let value: String
        let live: Bool
        let tag: String?
        let spoken: String
        var ok = false
    }
    let cells: [Cell]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    static func columns(count: Int, width: CGFloat, textScale: CGFloat) -> Int {
        var columns = min(min(4, count), max(1, Int(width / max(1, 62 * textScale))))
        if count == 4 && columns == 3 { columns = 2 }
        return max(1, columns)
    }

    var body: some View {
        let columns = BatteryReadingStrip.columns(count: cells.count, width: width, textScale: WidgetsGrid.textScale(typeSize))
        let rows: [[Cell]] = stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0..<min($0 + columns, cells.count)]) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(row) { cell in item(cell, inline: columns == 1) }
                    ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private func item(_ cell: Cell, inline: Bool) -> some View {
        let value = valueText(cell, inline: inline)
        Group {
            if inline {
                HStack(spacing: 8) { WidgetGlyph(key: cell.icon, size: 18).foregroundStyle(VoltPalette.muted); value }
            } else {
                VStack(spacing: 3) { WidgetGlyph(key: cell.icon, size: 18).foregroundStyle(VoltPalette.muted); value }
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: inline ? .leading : .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.spoken)
    }

    private func valueText(_ cell: Cell, inline: Bool) -> some View {
        let ink: Color = cell.ok ? VoltPalette.ok : cell.live ? VoltPalette.text : VoltPalette.muted
        return HStack(spacing: 4) {
            Text(cell.value).font(VoltTypeSpec(.bold, 15, .subheadline).font).foregroundStyle(ink)
                .lineLimit(2).minimumScaleFactor(12 / 15).multilineTextAlignment(inline ? .leading : .center)
            if let tag = cell.tag {
                Text(tag).font(VoltType.tag.font).foregroundStyle(VoltPalette.lab).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(VoltPalette.raised))
            }
        }
        .frame(maxWidth: inline ? .infinity : nil, alignment: inline ? .leading : .center)
    }
}
