// The home-screen widgets (the owner's set, work/council/owner-pages/ios-home-widgets-options.html): Battery overview
// (small, Widgets Home's battery cell; also the Lock Screen's circular, rectangular and inline accessories), Charging
// (medium, Clean Home's charging view with the model's photo, its parked battery view while not charging) and Lock bar
// (small, the last known lock state; a tap opens Volt on Home's lock bar, nothing else). They draw the app's snapshot
// (Live/Shared/VoltWidgetSnapshot.swift) as given: no words of their own, no Bluetooth, no writes. Text is never
// shrunk: every label has its rungs (the narrow-label ladder: full, abbreviated, then an icon) and the first that fits
// is drawn; a long scooter name truncates. Their names and gallery lines come from the Widgets table (gen_ios_catalog).

import SwiftUI
import UIKit
import WidgetKit

extension VoltWidgetMoment: TimelineEntry {}

struct VoltHomeProvider: TimelineProvider {
    func placeholder(in context: Context) -> VoltWidgetMoment { VoltWidgetMoment(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (VoltWidgetMoment) -> Void) {
        completion(VoltWidgetMoment(date: Date(), snapshot: VoltWidgetStore.read(VoltWidgetStore.container())))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VoltWidgetMoment>) -> Void) {
        let moments = VoltWidgetTimeline.moments(VoltWidgetStore.read(VoltWidgetStore.container()), now: Date())
        // The app reloads the timelines whenever it writes; nothing changes after the last moment until then.
        completion(Timeline(entries: moments, policy: .never))
    }
}

struct VoltBatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: VoltWidgetStore.batteryKind, provider: VoltHomeProvider()) { moment in
            VoltBatteryWidgetView(moment: moment).dynamicTypeSize(...VoltWidgetText.largest)
        }
        .configurationDisplayName(Text("dashboard_model_type_battery", tableName: "Widgets"))
        .description(Text("ios_widget_battery_description", tableName: "Widgets"))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct VoltChargingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: VoltWidgetStore.chargingKind, provider: VoltHomeProvider()) { moment in
            VoltChargingWidgetView(moment: moment).dynamicTypeSize(...VoltWidgetText.largest)
        }
        .configurationDisplayName(Text("dashboard_model_type_charging", tableName: "Widgets"))
        .description(Text("ios_widget_charging_description", tableName: "Widgets"))
        .supportedFamilies([.systemMedium])
    }
}

struct VoltLockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: VoltWidgetStore.lockKind, provider: VoltHomeProvider()) { moment in
            VoltLockWidgetView(moment: moment).dynamicTypeSize(...VoltWidgetText.largest)
        }
        .configurationDisplayName(Text("dashboard_model_type_lockbar", tableName: "Widgets"))
        .description(Text("ios_widget_lock_description", tableName: "Widgets"))
        .supportedFamilies([.systemSmall])
    }
}

// MARK: Look

/// Ui.java's colours (BatteryCellLook.Colors), light and dark.
/// Widgets stop growing with the text size here, as iOS's own do: past it the essentials (the percentage, the state)
/// would push out everything else.
enum VoltWidgetText { static let largest = DynamicTypeSize.xxLarge }

enum VoltWidgetPalette {
    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static func background(_ dark: Bool) -> Color { color(dark ? 0x1F201E : 0xFFFFFF) }
    static func text(_ dark: Bool) -> Color { color(dark ? 0xF4F5F0 : 0x161716) }
    static func muted(_ dark: Bool) -> Color { color(dark ? 0x9A9C95 : 0x62645E) }
    static func raised(_ dark: Bool) -> Color { color(dark ? 0x2A2B28 : 0xECECE8) }
    static func accent(_ dark: Bool) -> Color { color(dark ? 0xE32B2F : 0xD3252A) }
    static func ok(_ dark: Bool) -> Color { color(dark ? 0x5FCB7E : 0x1E8E3E) }
}

/// The text scale for a Dynamic Type size (UIFontMetrics' body scale), for the drawn cell.
enum VoltWidgetScale {
    static func of(_ size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits)
    }
}

/// The first rung that fits on one line (ViewThatFits), else the icon.
struct VoltRungs: View {
    let rungs: [String]
    var icon: String? = nil
    var font: Font
    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, rung in
                Text(rung).font(font).lineLimit(1).fixedSize()
            }
            if let icon { Image(systemName: icon).font(font) } else { Color.clear.frame(width: 0, height: 0) }
        }
    }
}

/// The footer every widget carries once its readings are last known: "Last seen 9:41 PM", "9:41 PM", then a clock.
struct VoltSeenLine: View {
    let moment: VoltWidgetMoment
    let dark: Bool
    var body: some View {
        if !moment.seen.isEmpty {
            VoltRungs(rungs: moment.seen, icon: "clock", font: VoltLiveStyle.saira(12, "Saira-Regular", relativeTo: .caption))
                .foregroundStyle(VoltWidgetPalette.muted(dark))
                .accessibilityLabel(moment.seen.first ?? "")
        }
    }
}

/// The scooter's name over a widget: one line, truncated in the middle.
struct VoltNameLine: View {
    let name: String
    let dark: Bool
    var body: some View {
        Text(name)
            .font(VoltLiveStyle.saira(13, "Saira-SemiBold", relativeTo: .footnote))
            .foregroundStyle(VoltWidgetPalette.text(dark))
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// No scooter chosen (or forgotten): the symbol alone, no words (the widget has none of its own).
struct VoltEmptyWidget: View {
    let symbol: String
    let dark: Bool
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(VoltWidgetPalette.muted(dark))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

// MARK: Battery overview

struct VoltBatteryWidgetView: View {
    let moment: VoltWidgetMoment
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let dark = scheme == .dark
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .accessoryInline: inline
            default: small(dark)
            }
        }
        .containerBackground(for: .widget) {
            if family == .systemSmall { VoltWidgetPalette.background(dark) } else { AccessoryWidgetBackground() }
        }
    }

    @ViewBuilder private func small(_ dark: Bool) -> some View {
        if let s = moment.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                VoltNameLine(name: s.name, dark: dark)
                VoltBatteryCell(battery: s.battery, fresh: moment.fresh, dark: dark, accented: mode != .fullColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VoltSeenLine(moment: moment, dark: dark)
            }
        } else {
            VoltEmptyWidget(symbol: "battery.0percent", dark: dark)
        }
    }

    private var level: Double? { moment.snapshot?.battery.percent }

    @ViewBuilder private var circular: some View {
        if let s = moment.snapshot {
            Gauge(value: (level ?? 0) / 100) {
                Image(systemName: s.charging != nil ? "bolt.fill" : "battery.75percent")
            } currentValueLabel: {
                Text(s.battery.amount).font(.system(.body, design: .rounded).weight(.semibold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel(moment.fresh ? s.battery.spoken : s.battery.spokenStale)
        } else {
            Image(systemName: "battery.0percent").font(.title3)
        }
    }

    @ViewBuilder private var rectangular: some View {
        if let s = moment.snapshot {
            VStack(alignment: .leading, spacing: 1) {
                Text(s.name).font(.headline).lineLimit(1).truncationMode(.middle).widgetAccentable()
                HStack(spacing: 4) {
                    Text(s.battery.before + s.battery.amount + s.battery.unit).font(.body.weight(.semibold)).lineLimit(1).fixedSize()
                    VoltRungs(rungs: s.battery.line, font: .body)
                }
                if !moment.seen.isEmpty { VoltRungs(rungs: moment.seen, icon: "clock", font: .caption) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            Image(systemName: "battery.0percent").font(.title3)
        }
    }

    @ViewBuilder private var inline: some View {
        if let s = moment.snapshot {
            ViewThatFits {
                Text(s.name + " " + s.battery.before + s.battery.amount + s.battery.unit)
                Text(s.battery.before + s.battery.amount + s.battery.unit)
            }
        } else {
            Image(systemName: "battery.0percent")
        }
    }
}

/// Widgets Home's battery cell (BatteryCellView) from the snapshot's words and colours: the rounded tank, the fill rising
/// to the level over the quiet diagonal texture, the percentage and one line (the range's widest rung that fits, or
/// Charging) inside the fill when it has room, above it otherwise. Muted for a last-known level. In a tinted or clear
/// home screen, the fill is the accented part.
struct VoltBatteryCell: View {
    let battery: VoltWidgetSnapshot.Battery
    let fresh: Bool
    let dark: Bool
    var accented = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction

    private var paints: VoltWidgetSnapshot.Paints {
        fresh ? (dark ? battery.dark : battery.light) : (dark ? battery.darkStale : battery.lightStale)
    }

    var body: some View {
        let scale = max(1, min(VoltWidgetScale.of(typeSize), 1.6))
        ZStack {
            Canvas { context, size in drawTank(&context, size) }
            Canvas { context, size in
                drawFill(&context, size)
                // Tinted and clear draw everything in one colour, so words crossing the fill are cut out of it instead.
                if accented { context.blendMode = .destinationOut; drawText(&context, size, scale, pass: .cutOut) }
            }
            .widgetAccentable()
            Canvas { context, size in drawText(&context, size, scale, pass: .drawn) }
        }
        .accessibilityElement()
        .accessibilityLabel(fresh ? battery.spoken : battery.spokenStale)
    }

    private func color(_ hex: UInt32) -> Color { accented ? .white : VoltWidgetPalette.color(hex) }
    private let corner: CGFloat = 14, edge: CGFloat = 1

    private func inner(_ size: CGSize) -> Path {
        Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: edge / 2, dy: edge / 2), cornerRadius: max(0, corner - edge / 2))
    }

    private func top(_ h: CGFloat) -> CGFloat { battery.percent.map { $0 > 0 ? h - h * CGFloat($0) / 100 : h } ?? h }

    private func drawTank(_ context: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        let p = paints
        context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: corner),
                     with: .color(accented ? Color.white.opacity(0.12) : color(p.track)))
        var inside = context
        inside.clip(to: inner(size))
        var lines = Path()
        var x = -h
        while x < w { lines.move(to: CGPoint(x: x, y: h)); lines.addLine(to: CGPoint(x: x + h, y: 0)); x += 12 }
        inside.stroke(lines, with: .color(accented ? Color.white.opacity(0.18) : color(p.texture)), lineWidth: 1)
        context.stroke(inner(size), with: .color(accented ? Color.white.opacity(0.35) : color(p.border)), lineWidth: edge)
    }

    private func drawFill(_ context: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        let t = top(h)
        guard t < h else { return }
        var inside = context
        inside.clip(to: inner(size))
        inside.fill(Path(CGRect(x: 0, y: t, width: w, height: h - t)), with: .color(accented ? Color.white.opacity(fresh ? 0.9 : 0.5) : color(paints.fill)))
    }

    /// Words are drawn in their own layer; in tinted and clear, the parts inside the fill are cut out of it instead.
    private enum TextPass { case drawn, cutOut }

    private func drawText(_ context: inout GraphicsContext, _ size: CGSize, _ scale: CGFloat, pass: TextPass) {
        let w = size.width, h = size.height
        guard w > 0, h > 0 else { return }
        let p = paints
        let t = top(h)
        let pad: CGFloat = 12, available = max(1, w - 2 * pad)
        let amountSize = 34 * scale, unitSize = 17 * scale, lineSize = 12 * scale
        let bold = "Saira-Bold", medium = "Saira-Medium"
        func width(_ s: String, _ font: String, _ size: CGFloat) -> CGFloat {
            s.isEmpty ? 0 : context.resolve(Text(s).font(.custom(font, fixedSize: size))).measure(in: CGSize(width: 10_000, height: 10_000)).width
        }
        let line = battery.line.first { width($0, medium, lineSize) <= available } ?? ""
        let capHeight = amountSize * 0.7
        let gap: CGFloat = line.isEmpty ? 0 : 5, lineHeight: CGFloat = line.isEmpty ? 0 : lineSize
        let block = capHeight + gap + lineHeight
        let fillHeight = h - t
        let fits = fillHeight >= block + 18
        let blockTop = fits ? t + (fillHeight - block) / 2 : max(pad, t - 10 - block)
        // Tinted and clear: the words are cut out of the fill wherever they cross it, and drawn only above it.
        if accented, pass == .drawn {
            if fits { return }
            context.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: t)))
        }
        let ink: Color = accented ? (pass == .cutOut ? .black : .white) : color(fits ? p.inkInside : p.inkAbove)
        let baseline = blockTop + capHeight
        let beforeWidth = battery.before.isEmpty ? 0 : width(battery.before, bold, unitSize) + 2
        let amountWidth = width(battery.amount, bold, amountSize)
        let unitWidth = battery.unit.isEmpty ? 0 : width(battery.unit, bold, unitSize) + 2
        let rtl = direction == .rightToLeft
        var x = rtl ? w - pad - (beforeWidth + amountWidth + unitWidth) : pad
        func put(_ s: String, _ size: CGFloat) {
            guard !s.isEmpty else { return }
            context.draw(context.resolve(Text(s).font(.custom(bold, fixedSize: size)).foregroundStyle(ink)),
                         at: CGPoint(x: x, y: baseline), anchor: UnitPoint(x: 0, y: 0.78))
        }
        if !battery.before.isEmpty { put(battery.before, unitSize); x += beforeWidth }
        put(battery.amount, amountSize)
        x += amountWidth + 2
        put(battery.unit, unitSize)
        if !line.isEmpty {
            context.draw(context.resolve(Text(line).font(.custom(medium, fixedSize: lineSize)).foregroundStyle(ink)),
                         at: CGPoint(x: rtl ? w - pad : pad, y: baseline + gap + lineHeight * 0.9), anchor: UnitPoint(x: rtl ? 1 : 0, y: 0.78))
        }
    }
}

// MARK: Charging

struct VoltChargingWidgetView: View {
    let moment: VoltWidgetMoment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let dark = scheme == .dark
        Group {
            if let s = moment.snapshot {
                HStack(alignment: .center, spacing: 12) {
                    if s.photo, let image = VoltWidgetPhoto.image() {
                        VoltWidgetPhoto.view(image, mode: mode)
                            .frame(maxWidth: 120, maxHeight: .infinity)
                            .accessibilityLabel(s.photoLabel)
                    }
                    // The column's ladder at larger text: the name goes first, then the pill, then the bar; the
                    // percentage, the time and "last seen" stay.
                    ViewThatFits(in: .vertical) {
                        column(s, dark, name: true, pill: true, bar: true)
                        column(s, dark, name: false, pill: true, bar: true)
                        column(s, dark, name: false, pill: false, bar: true)
                        column(s, dark, name: false, pill: false, bar: false)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            } else {
                VoltEmptyWidget(symbol: "bolt.batteryblock", dark: dark)
            }
        }
        .containerBackground(for: .widget) { VoltWidgetPalette.background(dark) }
    }

    private func column(_ s: VoltWidgetSnapshot, _ dark: Bool, name: Bool, pill: Bool, bar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if name { VoltNameLine(name: s.name, dark: dark) }
            if let c = s.charging { charging(c, s, dark, pill: pill, bar: bar) } else { parked(s, dark, bar: bar) }
            Spacer(minLength: 0)
            VoltSeenLine(moment: moment, dark: dark)
        }
    }

    /// Clean Home's charging view: the pill, the percentage, the bar with the limit's mark, the time tile.
    @ViewBuilder private func charging(_ c: VoltWidgetSnapshot.Charging, _ s: VoltWidgetSnapshot, _ dark: Bool, pill: Bool, bar: Bool) -> some View {
        let fresh = moment.fresh
        VStack(alignment: .leading, spacing: 6) {
            if pill { HStack(spacing: 5) {
                Image(systemName: "bolt.fill").font(.caption.weight(.bold))
                VoltRungs(rungs: c.pill, font: VoltLiveStyle.saira(12, "Saira-SemiBold", relativeTo: .caption))
            }
            .padding(.horizontal, 9).padding(.vertical, 3)
            .foregroundStyle(fresh ? VoltWidgetPalette.accent(dark) : VoltWidgetPalette.muted(dark))
            .background(Capsule().fill(fresh ? VoltWidgetPalette.accent(dark).opacity(0.14) : VoltWidgetPalette.raised(dark)))
            .widgetAccentable() }
            Text(s.battery.before + s.battery.amount + s.battery.unit)
                .font(VoltLiveStyle.saira(30, "Saira-Bold", relativeTo: .title))
                .foregroundStyle(fresh ? VoltWidgetPalette.text(dark) : VoltWidgetPalette.muted(dark))
                .lineLimit(1).fixedSize()
            if bar { VoltChargeBar(level: c.level, limit: c.limit, fresh: fresh, dark: dark).frame(height: 8) }
            if !c.timeValue.isEmpty {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(c.timeLabel.enumerated()), id: \.offset) { _, label in timeRow(label, c, dark) }
                    timeRow(nil, c, dark)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.spoken)
    }

    private func timeRow(_ label: String?, _ c: VoltWidgetSnapshot.Charging, _ dark: Bool) -> some View {
        HStack(spacing: 6) {
            if let label {
                Text(label).font(VoltLiveStyle.saira(13, "Saira-Regular", relativeTo: .footnote)).foregroundStyle(VoltWidgetPalette.muted(dark))
                    .lineLimit(1).fixedSize()
            } else {
                Image(systemName: "clock").font(.footnote).foregroundStyle(VoltWidgetPalette.muted(dark))
            }
            VoltRungs(rungs: c.timeValue, font: VoltLiveStyle.saira(13, "Saira-SemiBold", relativeTo: .footnote))
                .foregroundStyle(c.timeMuted || !moment.fresh ? VoltWidgetPalette.muted(dark) : VoltWidgetPalette.text(dark))
        }
    }

    /// Clean Home's parked battery view: the percentage and the range, with the photo beside them.
    @ViewBuilder private func parked(_ s: VoltWidgetSnapshot, _ dark: Bool, bar: Bool) -> some View {
        let fresh = moment.fresh
        VStack(alignment: .leading, spacing: 4) {
            Text(s.battery.before + s.battery.amount + s.battery.unit)
                .font(VoltLiveStyle.saira(30, "Saira-Bold", relativeTo: .title))
                .foregroundStyle(fresh ? VoltWidgetPalette.text(dark) : VoltWidgetPalette.muted(dark))
                .lineLimit(1).fixedSize()
            if bar { VoltChargeBar(level: s.battery.percent, limit: nil, fresh: fresh, dark: dark).frame(height: 8) }
            VoltRungs(rungs: s.battery.line, font: VoltLiveStyle.saira(13, "Saira-Medium", relativeTo: .footnote))
                .foregroundStyle(VoltWidgetPalette.muted(dark))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(fresh ? s.battery.spoken : s.battery.spokenStale)
    }
}

/// The charging view's bar: the level's fill and, with a limit, its mark.
struct VoltChargeBar: View {
    let level: Double?
    let limit: Double?
    let fresh: Bool
    let dark: Bool
    @Environment(\.widgetRenderingMode) private var mode
    var body: some View {
        // Tinted and clear draw everything in one colour, keeping only its opacity: the track is faint there, so the
        // level still reads against it.
        let accented = mode != .fullColor
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(accented ? Color.white.opacity(0.22) : VoltWidgetPalette.raised(dark))
                Capsule().fill(fresh ? VoltWidgetPalette.accent(dark) : VoltWidgetPalette.muted(dark))
                    .frame(width: w * CGFloat(max(0, min(100, level ?? 0))) / 100)
                    .widgetAccentable()
                if let limit, limit > 0, limit < 100 {
                    Rectangle().fill(VoltWidgetPalette.ok(dark)).frame(width: 2).offset(x: w * CGFloat(limit) / 100 - 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The model's photo the app wrote beside the snapshot.
enum VoltWidgetPhoto {
    static func image() -> UIImage? {
        guard let folder = VoltWidgetStore.container() else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(VoltWidgetStore.photoFile).path)
    }

    @ViewBuilder static func view(_ image: UIImage, mode: WidgetRenderingMode) -> some View {
        if #available(iOS 18.0, *) {
            Image(uiImage: image).resizable().widgetAccentedRenderingMode(.desaturated).scaledToFit()
        } else {
            Image(uiImage: image).resizable().scaledToFit()
        }
    }
}

// MARK: Lock bar

struct VoltLockWidgetView: View {
    let moment: VoltWidgetMoment
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            if let s = moment.snapshot {
                VStack(alignment: .leading, spacing: 6) {
                    VoltNameLine(name: s.name, dark: dark)
                    Spacer(minLength: 0)
                    Image(systemName: symbol(s.lock.state))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(moment.fresh && s.lock.state != .unknown ? VoltWidgetPalette.accent(dark) : VoltWidgetPalette.muted(dark))
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(s.lock.words)
                        .font(VoltLiveStyle.saira(20, "Saira-SemiBold", relativeTo: .title3))
                        .foregroundStyle(moment.fresh ? VoltWidgetPalette.text(dark) : VoltWidgetPalette.muted(dark))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    VoltSeenLine(moment: moment, dark: dark)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                VoltEmptyWidget(symbol: "lock", dark: dark)
            }
        }
        // A tap opens Volt on Home, where the lock bar is (VoltLinks): it never locks or unlocks.
        .widgetURL(URL(string: "volt://home/lock"))
        .containerBackground(for: .widget) { VoltWidgetPalette.background(dark) }
    }

    private func symbol(_ state: VoltWidgetSnapshot.Lock.State) -> String {
        switch state {
        case .locked: return "lock.fill"
        case .unlocked: return "lock.open.fill"
        case .unknown: return "lock"
        }
    }
}
