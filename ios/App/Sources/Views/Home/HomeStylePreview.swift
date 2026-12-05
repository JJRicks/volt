// A drawn picture of one Home style (HomeStylePreview.java), on the Home style picker's cards: setup's last step and
// Settings › Home style. Drawn, not captured, as Android draws it: the app's colours for the current look, the scooter's
// photo (none for a model with no bundled photo, the UT5 MAX's as a stand-in before a model is known), its name, and
// sample readings in the owner's units (HomeStylePreviewSamples). Clean: its header with Search and Settings, the battery
// card, the Lock bar, the scooter's four quick actions as round buttons with the names Clean shows under them, and the
// subjects. Widgets: its header with the RIDE pill and the pencil, the battery widget, the Lock bar, the power,
// temperature and battery health tiles, this model's Setting tiles, the Ride recorder and the dock with the subjects it
// shows at this width and text size, then All. Words with no sample value are soft bars.
//
// Everything is laid out on Android's 320 x 568 phone canvas and scaled to the view, so it keeps a phone's proportions.
// The card speaks for itself (name, line, selected): the drawing is hidden from VoiceOver, as Android's.

import SwiftUI
import UIKit
import VoltKit

struct HomeStylePreview: View {
    let clean: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.voltWindow) private var measuredWindow

    /// HomeStylePreview.VIRTUAL_WIDTH and VIRTUAL_HEIGHT: the phone-sized canvas, in points.
    static let virtualWidth: CGFloat = 320, virtualHeight: CGFloat = 568
    /// Never taller than this (MAX_HEIGHT_DP), nor than this share of the window (WINDOW_SHARE).
    static let maxHeight: CGFloat = 300, windowShare: CGFloat = 0.4

    /// onMeasure: the canvas's proportions at this width, capped.
    static func height(width: CGFloat, window: CGFloat) -> CGFloat {
        min(min(maxHeight, (window * windowShare).rounded()), (width * virtualHeight / virtualWidth).rounded())
    }

    var body: some View {
        let parts = Parts(model: model, typeSize: typeSize, window: VoltScene.window(measuredWindow))
        let dark = scheme == .dark
        GeometryReader { geo in
            Canvas { context, size in
                Drawing(parts: parts, dark: dark, clean: clean).draw(&context, size)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }

    /// What the drawing shows, read from the app (HomeStylePreview's constructor).
    struct Parts {
        let photo: UIImage?
        /// The scooter's name, or "" (a bar is drawn).
        let name: String
        let samples: HomeStylePreviewSamples
        /// Clean's four: the round glyph and the first name that fits whole (QuickAccessGrid.roundNames).
        let quick: [(glyph: String, names: [String])]
        let settingTiles: [String]
        let subjects: [(icon: String, title: String)]
        let dock: [(icon: String, label: String)]
        let ride: String

        @MainActor init(model: AppModel, typeSize: DynamicTypeSize, window: CGSize) {
            let descriptor = model.homeDescriptor
            // The stand-in only before a model is known: a known model with no bundled photo shows none, as on Home.
            photo = descriptor == nil ? HomeStylePreview.fallbackPhoto : ParkedPhoto.image(for: descriptor)
            // The name Home's header shows (DashboardScreen.headerName): the simulated scooter's while simulating.
            if let connection = model.homeConnection, connection.isSimulated { name = connection.title }
            else { name = model.activeScooter.map { model.displayName($0) } ?? "" }
            samples = HomeStylePreviewSamples(units: UnitPreferences.units(model.settings),
                                              temperature: UnitPreferences.temperature(model.settings))
            quick = model.homeQuickIDs().compactMap { id in
                guard let entry = HomeQuickActions.entry(id) else { return nil }
                return (HomeQuickActions.roundGlyph(id, entry.icon), HomeRoundNames.ladder(entry).compactMap { $0 }.filter { !$0.isEmpty })
            }
            settingTiles = ModelTiles.settingTiles(descriptor).compactMap { QuickAccessActions.find($0)?.icon }
            let registry = AreaRegistry.shared.subjects
            subjects = HubPages.subjects.compactMap { id in registry[id] == nil ? nil : (HubPages.icon(id), HubPages.title(id) ?? id) }
            // A phone's dock at this window's width (no wider than a large phone), at the dock's own text scale.
            let room = max(0, min(window.width, 412) - 2 * 14 - 2 * 4)
            let shown = WidgetsDockRule.subjects(width: room, textScale: WidgetsGrid.textScale(typeSize), available: Set(registry.keys))
            dock = shown.map { (HubPages.icon($0), WidgetsDockRule.shortName($0)) } + [("more", TextCatalog.string("hub_all"))]
            ride = TextCatalog.string("riding_ride_button")
        }
    }

    /// The stand-in photo before a scooter is known, decoded once.
    @MainActor static let fallbackPhoto: UIImage? = {
        guard let path = Bundle.main.path(forResource: "ut5max", ofType: "webp"), let image = UIImage(contentsOfFile: path) else { return nil }
        let side = 240.0, scale = min(1, side / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }()
}

/// onDraw and its pieces, in the canvas's points.
private struct Drawing {
    let parts: HomeStylePreview.Parts
    let dark: Bool
    let clean: Bool

    private let w = HomeStylePreview.virtualWidth, h = HomeStylePreview.virtualHeight

    func draw(_ c: inout GraphicsContext, _ size: CGSize) {
        let height = size.height, width = min(size.width, height * w / h)
        guard width > 0, height > 0 else { return }
        let s = width / w
        let frame = CGRect(x: (size.width - width) / 2, y: (height - h * s) / 2, width: width, height: h * s)
        // The phone: the page's background inside a rounded frame, its content clipped to the corners.
        let shape = Path(roundedRect: frame, cornerRadius: 12, style: .continuous)
        c.fill(shape, with: .color(VoltPalette.background))
        var inner = c
        inner.clip(to: shape)
        inner.translateBy(x: frame.minX, y: frame.minY)
        inner.scaleBy(x: s, y: s)
        if clean { drawClean(&inner) } else { drawWidgets(&inner) }
        c.stroke(shape, with: .color(VoltPalette.outline), lineWidth: 1.5)
    }

    // MARK: Clean

    private func drawClean(_ c: inout GraphicsContext) {
        // Header: the connection line, then the name with Search and Settings.
        c.fill(Path(ellipseIn: CGRect(x: 16, y: 20, width: 8, height: 8)), with: .color(VoltPalette.ok))
        bar(&c, 30, 21, 128, 6)
        title(&c, 16, 70, 196, 22)
        roundButton(&c, 252, 62, "search")
        roundButton(&c, 288, 62, "gear")
        // The battery card.
        card(&c, 16, 90, 304, 262, 20, VoltPalette.surface)
        text(&c, parts.samples.charge, 30, 140, 140, 40, VoltPalette.text, bold: true)
        text(&c, parts.samples.range, 31, 164, 130, 14, VoltPalette.muted, bold: false)
        photo(&c, 150, 98, 298, 206)
        meter(&c, 30, 216, 290, 0.82)
        bar(&c, 30, 232, 54, 5)
        text(&c, parts.samples.odometer, 30, 252, 120, 13, VoltPalette.text, bold: true)
        bar(&c, 164, 232, 50, 5)
        bar(&c, 164, 243, 64, 8, VoltPalette.text)
        lockBar(&c, 16, 274, 304, 326)
        // The four quick actions: a grey circle, the first name that fits whole under it (never a cut name).
        let cell: CGFloat = (288 - 24) / 4
        for (i, action) in parts.quick.prefix(4).enumerated() {
            let x = 16 + CGFloat(i) * (cell + 8)
            c.fill(Path(ellipseIn: CGRect(x: x + cell / 2 - 22, y: 362 - 22, width: 44, height: 44)), with: .color(VoltPalette.raised))
            icon(&c, action.glyph, VoltPalette.text, x + cell / 2, 362, 20)
            if let name = action.names.first(where: { measure(&c, $0, 11, bold: false) <= cell + 4 }) {
                centred(&c, name, x + cell / 2, 401, .greatestFiniteMagnitude, 11, VoltPalette.muted)
            }
        }
        // The subjects: icon, name, a summary bar and the chevron, to the bottom of the page (Clean has no dock).
        card(&c, 16, 418, 304, h + 20, 18, VoltPalette.surface)
        var y: CGFloat = 418
        for (i, subject) in parts.subjects.enumerated() where y < h {
            if i > 0 { c.fill(Path(CGRect(x: 60, y: y, width: 244, height: 1)), with: .color(VoltPalette.outline)) }
            icon(&c, subject.icon, VoltPalette.accent, 38, y + 26, 18)
            text(&c, subject.title, 60, y + 24, 200, 14, VoltPalette.text, bold: false)
            bar(&c, 60, y + 33, CGFloat(70 + (i * 37) % 60), 5)
            icon(&c, "chevron", VoltPalette.muted, 286, y + 26, 13)
            y += 52
        }
    }

    // MARK: Widgets

    private func drawWidgets(_ c: inout GraphicsContext) {
        // Header: the name, the RIDE pill and the pencil.
        title(&c, 16, 42, 166, 22)
        card(&c, 192, 20, 268, 48, 14, VoltPalette.accent)
        icon(&c, "speed", .white, 208, 34, 14)
        text(&c, parts.ride, 220, 38, 44, 11, .white, bold: true, tracking: 0.06 * 11)
        roundButton(&c, 288, 34, "pencil")
        // The battery widget.
        card(&c, 16, 62, 304, 192, 20, VoltPalette.surface)
        text(&c, parts.samples.charge, 30, 108, 140, 36, VoltPalette.text, bold: true)
        text(&c, parts.samples.range, 31, 130, 130, 13, VoltPalette.muted, bold: false)
        photo(&c, 156, 70, 296, 166)
        meter(&c, 30, 176, 290, 0.82)
        lockBar(&c, 16, 202, 304, 250)
        // Reading tiles: power, temperature and battery health.
        let values = [parts.samples.power, parts.samples.temperature, parts.samples.health]
        let icons = ["bolt", "temperature", "heart"]
        let third: CGFloat = (288 - 16) / 3
        for i in 0..<3 {
            let x = 16 + CGFloat(i) * (third + 8)
            card(&c, x, 260, x + third, 330, 18, VoltPalette.surface)
            icon(&c, icons[i], VoltPalette.muted, x + 18, 278, 14)
            bar(&c, x + 30, 275, third - 44, 6)
            text(&c, values[i], x + 12, 316, third - 20, 17, VoltPalette.text, bold: true)
        }
        // Setting tiles: this model's.
        let count = CGFloat(max(1, parts.settingTiles.count))
        let tile = (288 - 8 * (count - 1)) / count
        for (i, key) in parts.settingTiles.enumerated() {
            let x = 16 + CGFloat(i) * (tile + 8)
            card(&c, x, 340, x + tile, 388, 16, VoltPalette.surface)
            c.fill(Path(ellipseIn: CGRect(x: x + 12, y: 350, width: 28, height: 28)), with: .color(VoltPalette.raised))
            icon(&c, key, VoltPalette.accent, x + 26, 364, 16)
            bar(&c, x + 48, 356, min(80, tile - 64), 6, VoltPalette.text)
            bar(&c, x + 48, 367, min(52, tile - 64), 5)
        }
        // The Ride recorder.
        card(&c, 16, 398, 304, 452, 18, VoltPalette.surface)
        c.fill(Path(ellipseIn: CGRect(x: 28, y: 410, width: 30, height: 30)), with: .color(VoltPalette.accent))
        icon(&c, "record", .white, 43, 425, 16)
        bar(&c, 68, 416, 96, 7, VoltPalette.text)
        bar(&c, 68, 429, 128, 5)
        dock(&c)
    }

    /// The dock over the page's bottom: its sheet edge to edge with rounded top corners and an outline along the top,
    /// the grab handle, and the shown subjects' icons on raised tiles over their short names, then All.
    private func dock(_ c: inout GraphicsContext) {
        let top = h - 82, itemsBottom = h - 10, l: CGFloat = 14, r = w - 14, corner: CGFloat = 26
        c.fill(Path(CGRect(x: 0, y: top - 12, width: w, height: h - top + 12)), with: .color(VoltPalette.background.opacity(200 / 255)))
        let sheet = UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner).path(in: CGRect(x: 0, y: top, width: w, height: h - top))
        c.fill(sheet, with: .color(VoltPalette.surface))
        var edge = c
        edge.clip(to: Path(CGRect(x: 0.5, y: top - 1, width: w - 1, height: h - top + 0.5)))
        edge.stroke(Path(roundedRect: CGRect(x: 0, y: top, width: w, height: h - top + corner), cornerRadius: corner), with: .color(VoltPalette.raised), lineWidth: 1)
        card(&c, w / 2 - 25.5, top + 8, w / 2 + 25.5, top + 14, 3, VoltPalette.outline)
        let step = (r - l - 8) / CGFloat(parts.dock.count), tileTop = top + 18, tile: CGFloat = 30
        for (i, item) in parts.dock.enumerated() {
            let x = l + 4 + step * (CGFloat(i) + 0.5)
            card(&c, x - tile / 2, tileTop, x + tile / 2, tileTop + tile, 10, VoltPalette.raised)
            icon(&c, item.icon, VoltPalette.accentText, x, tileTop + tile / 2, 16)
            centred(&c, item.label, x, itemsBottom - 8, step - 6, 10, VoltPalette.muted)
        }
    }

    // MARK: Pieces

    private func card(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat, _ radius: CGFloat, _ color: Color) {
        let most = min(radius, min(r - l, b - t) / 2)
        c.fill(Path(roundedRect: CGRect(x: l, y: t, width: r - l, height: b - t), cornerRadius: max(0, most)), with: .color(color))
    }

    /// A word with no sample value: a soft bar the height of its text.
    private func bar(_ c: inout GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color = VoltPalette.muted) {
        card(&c, x, y, x + width, y + height, height / 2, color.opacity((dark ? 90 : 70) / 255))
    }

    private func roundButton(_ c: inout GraphicsContext, _ cx: CGFloat, _ cy: CGFloat, _ key: String) {
        c.fill(Path(ellipseIn: CGRect(x: cx - 16, y: cy - 16, width: 32, height: 32)), with: .color(dark ? VoltPalette.surface : VoltPalette.raised))
        icon(&c, key, VoltPalette.text, cx, cy, 15)
    }

    /// The scooter's name, or a bar when there is none yet.
    private func title(_ c: inout GraphicsContext, _ x: CGFloat, _ baseline: CGFloat, _ width: CGFloat, _ size: CGFloat) {
        if parts.name.isEmpty { bar(&c, x, baseline - size * 0.7, width * 0.6, size * 0.7, VoltPalette.text) }
        else { text(&c, parts.name, x, baseline, width, size, VoltPalette.text, bold: true) }
    }

    private func meter(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ level: CGFloat) {
        card(&c, l, t, r, t + 7, 3.5, VoltPalette.muted.opacity(60 / 255))
        card(&c, l, t, l + (r - l) * level, t + 7, 3.5, VoltPalette.accent)
    }

    /// The photo, fitted at the box's right and kept in proportion.
    private func photo(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) {
        guard let photo = parts.photo, photo.size.width > 0, photo.size.height > 0 else { return }
        let scale = min((r - l) / photo.size.width, (b - t) / photo.size.height)
        let pw = photo.size.width * scale, ph = photo.size.height * scale
        c.draw(Image(uiImage: photo), in: CGRect(x: r - pw, y: t + (b - t - ph) / 2, width: pw, height: ph))
    }

    /// The Lock bar: a padlock disc at the start and its words.
    private func lockBar(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) {
        let height = b - t
        card(&c, l, t, r, b, height / 2, VoltPalette.surface)
        let radius = height / 2 - 6
        c.fill(Path(ellipseIn: CGRect(x: l + height / 2 - radius, y: t + height / 2 - radius, width: 2 * radius, height: 2 * radius)),
               with: .color(VoltPalette.raised))
        icon(&c, "lock", VoltPalette.text, l + height / 2, t + height / 2, 18)
        bar(&c, l + height + 10, t + height / 2 - 4, 92, 8, VoltPalette.text)
        bar(&c, r - 66, t + height / 2 - 3, 46, 6)
    }

    /// One of Volt's line icons centred at (cx, cy), or the nearest SF Symbol for a key not drawn yet.
    private func icon(_ c: inout GraphicsContext, _ key: String, _ color: Color, _ cx: CGFloat, _ cy: CGFloat, _ side: CGFloat) {
        if VoltLineIcon.drawn.contains(key) || VoltLineIcon.drawnForSetup.contains(key) {
            var g = c
            g.translateBy(x: cx - side / 2, y: cy - side / 2)
            VoltLineIcon.draw(key, in: &g, side: side, shading: .color(color))
            return
        }
        let symbol: String
        switch key {
        case "more": symbol = "ellipsis"
        case "temperature": symbol = "thermometer.medium"
        case "heart": symbol = "heart"
        default: symbol = CleanQuickActions.symbol(key, open: false)
        }
        var image = c.resolve(Image(systemName: symbol))
        image.shading = .color(color)
        let size = image.size, fit = side * 0.8 / max(size.width, size.height, 1)
        c.draw(image, in: CGRect(x: cx - size.width * fit / 2, y: cy - size.height * fit / 2, width: size.width * fit, height: size.height * fit))
    }

    private func font(_ size: CGFloat, bold: Bool) -> Font {
        .custom((bold ? Saira.Weight.bold : Saira.Weight.medium).rawValue, fixedSize: size)
    }

    private func measure(_ c: inout GraphicsContext, _ value: String, _ size: CGFloat, bold: Bool) -> CGFloat {
        c.resolve(Text(value).font(font(size, bold: bold))).measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
    }

    /// The value on one line within `width`, ended with "…" where it doesn't fit (TextUtils.ellipsize).
    private func fitted(_ c: inout GraphicsContext, _ value: String, _ width: CGFloat, _ size: CGFloat, bold: Bool, tracking: CGFloat) -> GraphicsContext.ResolvedText {
        func resolve(_ s: String) -> GraphicsContext.ResolvedText {
            var t = c.resolve(Text(s).font(font(size, bold: bold)).tracking(tracking))
            t.shading = .foreground
            return t
        }
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let whole = resolve(value)
        if whole.measure(in: unbounded).width <= width { return whole }
        // The longest start of the name that fits with "…": a binary search over its characters (a pasted name tens of
        // thousands long takes about 16 measurements, not one per character), starting no longer than the width could
        // hold at a tenth of the font size per character.
        let chars = Array(value)
        var low = 0, high = min(chars.count - 1, Int(width / max(1, size * 0.1)))
        var best = resolve("")
        while low <= high {
            let mid = (low + high) / 2
            let candidate = resolve(String(chars[..<mid]) + "…")
            if candidate.measure(in: unbounded).width <= width { best = candidate; low = mid + 1 } else { high = mid - 1 }
        }
        return best
    }

    private func text(_ c: inout GraphicsContext, _ value: String, _ x: CGFloat, _ baseline: CGFloat, _ width: CGFloat, _ size: CGFloat,
                      _ color: Color, bold: Bool, tracking: CGFloat = 0) {
        guard !value.isEmpty else { return }
        var g = c
        var shown = fitted(&g, value, width, size, bold: bold, tracking: tracking)
        shown.shading = .color(color)
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let rise = shown.firstBaseline(in: unbounded)
        g.draw(shown, at: CGPoint(x: x, y: baseline - rise), anchor: .topLeading)
    }

    private func centred(_ c: inout GraphicsContext, _ value: String, _ cx: CGFloat, _ baseline: CGFloat, _ width: CGFloat, _ size: CGFloat, _ color: Color) {
        guard !value.isEmpty else { return }
        var g = c
        var shown = fitted(&g, value, width, size, bold: false, tracking: 0)
        shown.shading = .color(color)
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let rise = shown.firstBaseline(in: unbounded)
        g.draw(shown, at: CGPoint(x: cx, y: baseline - rise), anchor: .top)
    }
}
