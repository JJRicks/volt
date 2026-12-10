// Android's shared line icons (Ui.drawSymbol), drawn the same way: paths on a 24-unit grid, a 1.8-unit round-capped
// stroke, and the few filled parts where Android fills them. Home's subjects, quick actions and lock switch use these, so
// Ride and Cruise show Android's two different speedometers and Battery and Controls Android's outlines. A key Android
// draws that isn't here yet falls back to the nearest SF Symbol.

import SwiftUI

struct VoltLineIcon: View {
    let key: String
    var size: CGFloat
    var fallback: String? = nil

    /// The setup guide's own keys (Welcome's tiles, the path cards, Settings' setup checklist; #994's answer and way
    /// cards and the ways page's warning).
    static let drawnForSetup: Set<String> = ["download", "export", "tune", "settings", "info", "screen", "edit", "pencil", "warn"]

    static let drawn: Set<String> = ["speed", "speed_max", "speed_average", "clock", "history", "bulb", "stats", "chart", "analytics",
                                     "battery", "rides", "route", "lock", "unlock", "bolt", "energy", "record", "chevron", "back",
                                     "shield", "bars", "wrench", "gear", "search", "walk", "scooter", "check", "close", "plus", "home",
                                     "dashboard", "power", "bluetooth", "scan", "sound", "map", "copy", "hill",
                                     "more", "grip", "trash"]

    /// Riding mode's reading icons (RidingLayout.icon's keys that the shared set above doesn't draw): the chips, the
    /// labels' icon rung and Trace's key.
    static let drawnForRiding: Set<String> = ["trip", "stopwatch", "efficiency", "voltage", "current", "mode", "distance", "recording",
                                              "gps_accuracy", "temperature", "sun"]

    /// Widgets Home's edit glyphs that DashboardScreen draws itself (drawGlyph): the header's Undo and Redo, and the
    /// tools row's Layout grid (and any widget glyph keyed "grid").
    static let drawnForEdit: Set<String> = ["undo", "redo", "grid"]

    static func draws(_ key: String) -> Bool {
        drawn.contains(key) || drawnForSetup.contains(key) || drawnForRiding.contains(key) || drawnForEdit.contains(key)
    }

    var body: some View {
        if VoltLineIcon.draws(key) {
            // The canvas has `bleed` grid units of room on every side beyond the icon's square, which it keeps for
            // layout: a stroke that reaches past the 24-unit grid (the speaker's outer wave ends at 25.9) is drawn
            // whole instead of cut at the square's edge (owner, Dec 9: About's Notifications speaker).
            let room = size * VoltLineIcon.bleed / 24
            Canvas { context, canvas in
                context.translateBy(x: room, y: room)
                VoltLineIcon.draw(key, in: &context, side: min(canvas.width, canvas.height) - 2 * room)
            }
            .frame(width: size + 2 * room, height: size + 2 * room)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        } else {
            Image(systemName: fallback ?? "circle")
                .font(.system(size: size * 0.8, weight: .regular))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    /// The room, in grid units, a drawn icon may reach past its 24-unit square on each side without being cut.
    static let bleed: CGFloat = 3

    /// One icon into a square of `side` points, in the context's foreground style or the shading given.
    static func draw(_ key: String, in context: inout GraphicsContext, side: CGFloat, shading: GraphicsContext.Shading = .foreground) {
        let k = side / 24
        context.scaleBy(x: k, y: k)
        let style = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        let (strokes, fills) = paths(key)
        context.fill(fills, with: shading)
        context.stroke(strokes, with: shading, style: style)
    }

    /// One icon's stroked and filled paths on the 24-unit grid (Ui.drawSymbol's). Empty for a key not drawn here.
    static func paths(_ key: String) -> (strokes: Path, fills: Path) {
        var strokes = Path(), fills = Path()
        switch key {
        case "download", "export":
            // Ui.drawSymbol: an arrow down into a tray.
            line(&strokes, 12, 3, 12, 15)
            strokes.addLines([CGPoint(x: 7, y: 10), CGPoint(x: 12, y: 15), CGPoint(x: 17, y: 10)])
            strokes.addLines([CGPoint(x: 4, y: 16), CGPoint(x: 4, y: 21), CGPoint(x: 20, y: 21), CGPoint(x: 20, y: 16)])
        case "tune", "settings":
            // Three sliders, their knobs at 8, 15 and 8 (Android fills each knob in the surface colour over its line, so
            // the line stops at the knob here).
            for i in 0..<3 {
                let y = CGFloat(5 + i * 7), x: CGFloat = i == 1 ? 15 : 8
                line(&strokes, 3, y, x - 2.5, y); line(&strokes, x + 2.5, y, 21, y)
                strokes.addEllipse(in: circle(x, y, 2.5))
            }
        case "info":
            // Ui.drawSymbol's fallback: a circle, a stem and a dot.
            strokes.addEllipse(in: circle(12, 12, 9))
            line(&strokes, 12, 11, 12, 17)
            fills.addEllipse(in: circle(12, 7, 1))
        case "home", "dashboard":
            strokes.addLines([CGPoint(x: 3, y: 10), CGPoint(x: 12, y: 3), CGPoint(x: 21, y: 10)])
            strokes.addLines([CGPoint(x: 5, y: 9), CGPoint(x: 5, y: 21), CGPoint(x: 10, y: 21), CGPoint(x: 10, y: 15), CGPoint(x: 14, y: 15),
                              CGPoint(x: 14, y: 21), CGPoint(x: 19, y: 21), CGPoint(x: 19, y: 9)])
        case "scooter":
            strokes.addEllipse(in: circle(5, 19, 2.6)); strokes.addEllipse(in: circle(20, 19, 2.6))
            strokes.addLines([CGPoint(x: 5, y: 17), CGPoint(x: 8, y: 17), CGPoint(x: 11, y: 20), CGPoint(x: 17, y: 20)])
            strokes.addLines([CGPoint(x: 20, y: 17), CGPoint(x: 16, y: 4), CGPoint(x: 12, y: 4)])
        case "walk":
            fills.addEllipse(in: circle(13.5, 3.5, 2))
            strokes.addLines([CGPoint(x: 6, y: 12), CGPoint(x: 8, y: 8), CGPoint(x: 12, y: 7), CGPoint(x: 15, y: 11), CGPoint(x: 19, y: 12)])
            strokes.addLines([CGPoint(x: 12, y: 7), CGPoint(x: 10.5, y: 14), CGPoint(x: 7, y: 21)])
            strokes.addLines([CGPoint(x: 10.5, y: 14), CGPoint(x: 15, y: 16), CGPoint(x: 16.5, y: 21)])
        case "speed", "speed_average", "speed_max":
            // The speedometer; Max speed's needle points out to a solid marker past the dial's upper right.
            let average = key == "speed_average", max = key == "speed_max"
            arc(&strokes, CGRect(x: 3, y: 4, width: 18, height: 18), 160, 220)
            strokes.move(to: CGPoint(x: 5, y: 18)); strokes.addLine(to: CGPoint(x: 19, y: 18))
            strokes.move(to: CGPoint(x: 12, y: 15))
            strokes.addLine(to: average ? CGPoint(x: 12, y: 8) : max ? CGPoint(x: 16.6, y: 9.2) : CGPoint(x: 17, y: 8))
            fills.addEllipse(in: circle(12, 15, 1.7))
            if average { fills.addEllipse(in: circle(12, 4, 2.4)) }
            if max {
                var mark = Path()
                mark.addLines([CGPoint(x: 18.9, y: 6.1), CGPoint(x: 22.5, y: 5.3), CGPoint(x: 19.7, y: 2.5)]); mark.closeSubpath()
                fills.addPath(mark); strokes.addPath(mark)
            }
        case "clock", "history":
            let history = key == "history"
            arc(&strokes, CGRect(x: 4, y: 4, width: 17, height: 17), history ? -75 : 0, history ? 305 : 360)
            strokes.addLines([CGPoint(x: 12.5, y: 8), CGPoint(x: 12.5, y: 13), CGPoint(x: 16, y: 15)])
            if history { strokes.addLines([CGPoint(x: 2, y: 4), CGPoint(x: 2, y: 10), CGPoint(x: 8, y: 10)]) }
        case "bulb":
            strokes.move(to: CGPoint(x: 9, y: 16.5))
            strokes.addCurve(to: CGPoint(x: 5.5, y: 9), control1: CGPoint(x: 9, y: 13.8), control2: CGPoint(x: 5.5, y: 12.6))
            strokes.addCurve(to: CGPoint(x: 12, y: 2.5), control1: CGPoint(x: 5.5, y: 5.3), control2: CGPoint(x: 8.4, y: 2.5))
            strokes.addCurve(to: CGPoint(x: 18.5, y: 9), control1: CGPoint(x: 15.6, y: 2.5), control2: CGPoint(x: 18.5, y: 5.3))
            strokes.addCurve(to: CGPoint(x: 15, y: 16.5), control1: CGPoint(x: 18.5, y: 12.6), control2: CGPoint(x: 15, y: 13.8))
            strokes.closeSubpath()
            line(&strokes, 9.5, 19.5, 14.5, 19.5); line(&strokes, 10.5, 22, 13.5, 22)
        case "stats", "chart", "analytics":
            line(&strokes, 4, 3, 4, 20); line(&strokes, 4, 20, 21, 20)
            strokes.addLines([CGPoint(x: 7, y: 15), CGPoint(x: 11, y: 10), CGPoint(x: 15, y: 13), CGPoint(x: 21, y: 5)])
        case "battery":
            strokes.addRoundedRect(in: CGRect(x: 3, y: 6, width: 17, height: 12), cornerSize: CGSize(width: 2, height: 2))
            line(&strokes, 22, 10, 22, 14)
            fills.addRoundedRect(in: CGRect(x: 6, y: 9, width: 8, height: 6), cornerSize: CGSize(width: 1, height: 1))
        case "rides", "route":
            strokes.addEllipse(in: circle(6, 5, 2.5)); strokes.addEllipse(in: circle(18, 19, 2.5))
            strokes.move(to: CGPoint(x: 6, y: 8))
            strokes.addCurve(to: CGPoint(x: 19, y: 12), control1: CGPoint(x: 6, y: 14), control2: CGPoint(x: 19, y: 7))
            strokes.addCurve(to: CGPoint(x: 9, y: 18), control1: CGPoint(x: 19, y: 16), control2: CGPoint(x: 9, y: 12))
            strokes.addLine(to: CGPoint(x: 15, y: 18))
        case "lock", "unlock":
            strokes.addRoundedRect(in: CGRect(x: 5, y: 10, width: 14, height: 11), cornerSize: CGSize(width: 2, height: 2))
            var shackle = Path()
            arc(&shackle, CGRect(x: 8, y: 3, width: 8, height: 12), key == "unlock" ? 210 : 180, key == "unlock" ? 150 : 180)
            strokes.addPath(shackle)
            line(&strokes, 12, 14, 12, 17)
        case "bolt", "energy":
            strokes.addLines([CGPoint(x: 14, y: 2), CGPoint(x: 5, y: 14), CGPoint(x: 11, y: 14), CGPoint(x: 10, y: 22), CGPoint(x: 20, y: 10),
                              CGPoint(x: 13, y: 10)])
            strokes.closeSubpath()
        case "bluetooth", "scan":
            strokes.addLines([CGPoint(x: 12, y: 2), CGPoint(x: 18, y: 7), CGPoint(x: 6, y: 17)])
            strokes.addLines([CGPoint(x: 6, y: 7), CGPoint(x: 18, y: 17), CGPoint(x: 12, y: 22), CGPoint(x: 12, y: 2)])
        case "hill":
            strokes.addLines([CGPoint(x: 2, y: 20), CGPoint(x: 10, y: 6), CGPoint(x: 14, y: 13), CGPoint(x: 17, y: 8), CGPoint(x: 22, y: 20)])
            strokes.closeSubpath()
        case "power":
            arc(&strokes, CGRect(x: 4, y: 4, width: 16, height: 16), -45, 270); line(&strokes, 12, 2, 12, 11)
        case "record":
            strokes.addEllipse(in: circle(12, 12, 8.5)); fills.addEllipse(in: circle(12, 12, 4.5))
        case "screen":
            strokes.addRoundedRect(in: CGRect(x: 6, y: 2, width: 12, height: 20), cornerSize: CGSize(width: 2, height: 2))
            line(&strokes, 10, 19, 14, 19)
        case "edit", "pencil":
            strokes.move(to: CGPoint(x: 4, y: 16)); strokes.addLine(to: CGPoint(x: 15.5, y: 4.5))
            strokes.addQuadCurve(to: CGPoint(x: 18.5, y: 4.5), control: CGPoint(x: 17, y: 3))
            strokes.addLine(to: CGPoint(x: 20, y: 6)); strokes.addQuadCurve(to: CGPoint(x: 20, y: 9), control: CGPoint(x: 21.5, y: 7.5))
            // lineTo, as Android's: addLines would start a new subpath at (20, 9), and the close would draw back to it.
            strokes.addLine(to: CGPoint(x: 8, y: 20)); strokes.addLine(to: CGPoint(x: 3, y: 21)); strokes.closeSubpath()
            line(&strokes, 14, 6, 19, 11); line(&strokes, 4, 16, 8, 20)
        case "warn":
            // OnboardingScreen.WarnIcon (the ways page's warning): a triangle with an exclamation mark.
            strokes.addLines([CGPoint(x: 12, y: 4), CGPoint(x: 2.8, y: 19.5), CGPoint(x: 21.2, y: 19.5)]); strokes.closeSubpath()
            line(&strokes, 12, 10, 12, 14.5)
            fills.addEllipse(in: circle(12, 17.3, 1.1))
        case "chevron", "back":
            let back = key == "back"
            strokes.addLines([CGPoint(x: back ? 15 : 9, y: 5), CGPoint(x: back ? 8 : 16, y: 12), CGPoint(x: back ? 15 : 9, y: 19)])
        case "search":
            strokes.addEllipse(in: circle(10.5, 10.5, 6.5)); line(&strokes, 15.5, 15.5, 20.5, 20.5)
        case "check":
            strokes.addLines([CGPoint(x: 4, y: 12), CGPoint(x: 9, y: 17), CGPoint(x: 20, y: 6)])
        case "close":
            line(&strokes, 5, 5, 19, 19); line(&strokes, 5, 19, 19, 5)
        case "plus":
            line(&strokes, 12, 4, 12, 20); line(&strokes, 4, 12, 20, 12)
        case "shield":
            strokes.move(to: CGPoint(x: 12, y: 2)); strokes.addLine(to: CGPoint(x: 21, y: 6)); strokes.addLine(to: CGPoint(x: 19, y: 15))
            strokes.addQuadCurve(to: CGPoint(x: 12, y: 22), control: CGPoint(x: 17, y: 20))
            strokes.addQuadCurve(to: CGPoint(x: 5, y: 15), control: CGPoint(x: 7, y: 20))
            strokes.addLine(to: CGPoint(x: 3, y: 6)); strokes.closeSubpath()
        case "bars":
            line(&strokes, 4, 20, 4, 16); line(&strokes, 9, 20, 9, 12); line(&strokes, 14, 20, 14, 8); line(&strokes, 19, 20, 19, 4)
        case "wrench":
            // An open-jawed head at the top right on a handle to the bottom left: drawn upright, turned 45°.
            var w = Path()
            arc(&w, CGRect(x: 7.5, y: 1.5, width: 9, height: 9), -55, 290)
            w.addLines([CGPoint(x: 9.4, y: 2.3), CGPoint(x: 10.6, y: 5.2), CGPoint(x: 13.4, y: 5.2), CGPoint(x: 14.6, y: 2.3)])
            w.addRoundedRect(in: CGRect(x: 10.3, y: 10.2, width: 3.4, height: 12.3), cornerSize: CGSize(width: 1.7, height: 1.7))
            let turn = CGAffineTransform(translationX: 12, y: 12).rotated(by: .pi / 4).translatedBy(x: -12, y: -12)
            strokes.addPath(w, transform: turn)
        case "gear":
            for i in 0..<32 {
                let angle = Double(i) * .pi / 16 - .pi / 2
                let radius: Double = i % 4 == 0 || i % 4 == 3 ? 10 : 7.8
                let p = CGPoint(x: 12 + radius * cos(angle), y: 12 + radius * sin(angle))
                if i == 0 { strokes.move(to: p) } else { strokes.addLine(to: p) }
            }
            strokes.closeSubpath()
            strokes.addEllipse(in: circle(12, 12, 3.3))
        case "sound":
            // Ui.drawIcon's speaker and its two waves (About's Notifications row, Lights' sound rows).
            strokes.addLines([CGPoint(x: 3, y: 9), CGPoint(x: 7, y: 9), CGPoint(x: 12, y: 5), CGPoint(x: 12, y: 19), CGPoint(x: 7, y: 15),
                              CGPoint(x: 3, y: 15)])
            strokes.closeSubpath()
            var waves = Path()
            arc(&waves, CGRect(x: 8, y: 6, width: 12, height: 12), -60, 120)
            arc(&waves, CGRect(x: 7, y: 2, width: 18, height: 20), -45, 90)
            strokes.addPath(waves)
        case "map":
            // A folded paper map: three panels and their two folds (About's Online map, Just back's basemap switch).
            strokes.addLines([CGPoint(x: 3, y: 6.5), CGPoint(x: 9, y: 4), CGPoint(x: 15, y: 6.5), CGPoint(x: 21, y: 4), CGPoint(x: 21, y: 17.5),
                              CGPoint(x: 15, y: 20), CGPoint(x: 9, y: 17.5), CGPoint(x: 3, y: 20)])
            strokes.closeSubpath()
            line(&strokes, 9, 4, 9, 17.5); line(&strokes, 15, 6.5, 15, 20)
        case "trip":
            // The distance ridden: from a start point along the way to a flag where the rider is now.
            strokes.addEllipse(in: circle(5, 19, 2.5))
            strokes.move(to: CGPoint(x: 7.5, y: 19))
            strokes.addCurve(to: CGPoint(x: 16, y: 15), control1: CGPoint(x: 12, y: 19), control2: CGPoint(x: 11, y: 15))
            strokes.addLines([CGPoint(x: 16, y: 15), CGPoint(x: 16, y: 3), CGPoint(x: 21, y: 5.5), CGPoint(x: 16, y: 8)])
        case "stopwatch":
            // Ride time: a stopwatch, its crown on top and its side button, so it isn't taken for the clock.
            strokes.addEllipse(in: circle(12, 13.5, 7.5))
            line(&strokes, 12, 6, 12, 3.5); line(&strokes, 9.5, 2.5, 14.5, 2.5)
            line(&strokes, 17.6, 7.9, 19.2, 6.3); line(&strokes, 12, 13.5, 15, 10.5)
        case "efficiency":
            // Energy per distance: a leaf, its midrib running from the stem to the tip.
            strokes.move(to: CGPoint(x: 5, y: 19))
            strokes.addCurve(to: CGPoint(x: 20, y: 4), control1: CGPoint(x: 3, y: 9), control2: CGPoint(x: 10, y: 3))
            strokes.addCurve(to: CGPoint(x: 5, y: 19), control1: CGPoint(x: 21, y: 14), control2: CGPoint(x: 15, y: 21))
            strokes.closeSubpath()
            line(&strokes, 5, 19, 14, 10); line(&strokes, 3, 21, 5, 19)
        case "voltage", "current":
            // A circuit diagram's meters: a circle around a V (voltmeter) or an A (ammeter).
            strokes.addEllipse(in: circle(12, 12, 9))
            if key == "voltage" {
                strokes.addLines([CGPoint(x: 8.5, y: 7.5), CGPoint(x: 12, y: 16.5), CGPoint(x: 15.5, y: 7.5)])
            } else {
                strokes.addLines([CGPoint(x: 8.3, y: 16.5), CGPoint(x: 12, y: 7.5), CGPoint(x: 15.7, y: 16.5)])
                line(&strokes, 9.6, 13.4, 14.4, 13.4)
            }
        case "mode":
            // Drive mode: a gear-shift pattern, the gates of a gearbox with a knob at each end.
            for x in [CGFloat(6), 12, 18] { strokes.addEllipse(in: circle(x, 5, 2)) }
            strokes.addEllipse(in: circle(6, 19, 2)); strokes.addEllipse(in: circle(12, 19, 2))
            line(&strokes, 6, 7, 6, 17); line(&strokes, 12, 7, 12, 17); line(&strokes, 18, 7, 18, 12); line(&strokes, 6, 12, 18, 12)
        case "distance":
            // The odometer's distance: an arrow spanning two end marks.
            line(&strokes, 3, 7, 3, 17); line(&strokes, 21, 7, 21, 17); line(&strokes, 6, 12, 18, 12)
            strokes.addLines([CGPoint(x: 9, y: 9), CGPoint(x: 6, y: 12), CGPoint(x: 9, y: 15)])
            strokes.addLines([CGPoint(x: 15, y: 9), CGPoint(x: 18, y: 12), CGPoint(x: 15, y: 15)])
        case "sun":
            // Brightness (riding mode's brightness row, Ui.drawSymbol's "sun"): a round sun and eight short rays.
            strokes.addEllipse(in: circle(12, 12, 4.5))
            for i in 0..<8 {
                let angle = Double.pi * Double(i) / 4
                line(&strokes, 12 + 7.5 * cos(angle), 12 + 7.5 * sin(angle), 12 + 10 * cos(angle), 12 + 10 * sin(angle))
            }
        case "recording":
            // Recording time: the record mark, a ring around a solid dot.
            strokes.addEllipse(in: circle(12, 12, 8.5)); fills.addEllipse(in: circle(12, 12, 4.5))
        case "gps_accuracy":
            // GPS accuracy: a location crosshair, the fix as a dot inside the ring of how far off it may be.
            strokes.addEllipse(in: circle(12, 12, 6.5))
            line(&strokes, 12, 2, 12, 5.5); line(&strokes, 12, 18.5, 12, 22); line(&strokes, 2, 12, 5.5, 12); line(&strokes, 18.5, 12, 22, 12)
            fills.addEllipse(in: circle(12, 12, 2.2))
        case "temperature":
            // A thermometer: the stem, the bulb's open arc and the mercury line.
            strokes.move(to: CGPoint(x: 9, y: 15)); strokes.addLine(to: CGPoint(x: 9, y: 5))
            strokes.addCurve(to: CGPoint(x: 15, y: 5), control1: CGPoint(x: 9, y: 1), control2: CGPoint(x: 15, y: 1))
            strokes.addLine(to: CGPoint(x: 15, y: 15))
            var bulb = Path()
            arc(&bulb, CGRect(x: 7, y: 12, width: 10, height: 10), -45, 270)
            strokes.addPath(bulb)
            line(&strokes, 12, 8, 12, 18)
        case "copy":
            // Two sheets: the front one whole, the back one's corner behind it (About's Licenses & attribution).
            strokes.addRoundedRect(in: CGRect(x: 8, y: 8, width: 13, height: 13), cornerSize: CGSize(width: 2, height: 2))
            strokes.addLines([CGPoint(x: 16, y: 5), CGPoint(x: 16, y: 3), CGPoint(x: 3, y: 3), CGPoint(x: 3, y: 16), CGPoint(x: 5, y: 16)])
        case "more":
            // The dock's All: three dots in a row.
            for x in stride(from: CGFloat(5), through: 19, by: 7) { fills.addEllipse(in: circle(x, 12, 1.8)) }
        case "grip":
            // The editor bar's move grip: two columns of three dots.
            for x in stride(from: CGFloat(8), through: 16, by: 8) {
                for y in stride(from: CGFloat(5), through: 19, by: 7) { fills.addEllipse(in: circle(x, y, 1.5)) }
            }
        case "undo", "redo":
            // DashboardScreen.drawGlyph: a hooked arrow back to the left; Redo is the same mirrored.
            var arrow = Path()
            arrow.addLines([CGPoint(x: 9, y: 4), CGPoint(x: 4, y: 9), CGPoint(x: 9, y: 14)])
            arrow.move(to: CGPoint(x: 4, y: 9)); arrow.addLine(to: CGPoint(x: 13, y: 9))
            arrow.addCurve(to: CGPoint(x: 13, y: 20), control1: CGPoint(x: 22, y: 9), control2: CGPoint(x: 22, y: 20))
            if key == "redo" {
                strokes.addPath(arrow, transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 24, ty: 0))
            } else {
                strokes.addPath(arrow)
            }
        case "grid":
            // DashboardScreen.drawGlyph: four 7-unit squares, 1.5 corners, 4 apart.
            for x in stride(from: CGFloat(3), through: 14, by: 11) {
                for y in stride(from: CGFloat(3), through: 14, by: 11) {
                    strokes.addRoundedRect(in: CGRect(x: x, y: y, width: 7, height: 7), cornerSize: CGSize(width: 1.5, height: 1.5))
                }
            }
        case "trash":
            line(&strokes, 4, 6, 20, 6)
            strokes.addLines([CGPoint(x: 9, y: 6), CGPoint(x: 9, y: 3), CGPoint(x: 15, y: 3), CGPoint(x: 15, y: 6)])
            strokes.addLines([CGPoint(x: 6, y: 6), CGPoint(x: 7, y: 21), CGPoint(x: 17, y: 21), CGPoint(x: 18, y: 6)])
            line(&strokes, 10, 10, 10.5, 17)
            line(&strokes, 14, 10, 13.5, 17)
        default:
            break
        }
        return (strokes, fills)
    }

    private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r) }

    private static func line(_ p: inout Path, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2))
    }

    /// Canvas.drawArc(oval, start, sweep): degrees clockwise from three o'clock, on the oval inside `rect`.
    private static func arc(_ p: inout Path, _ rect: CGRect, _ start: Double, _ sweep: Double) {
        var unit = Path()
        // On screen (y down), angles grow clockwise; SwiftUI's `clockwise: false` draws that way.
        unit.addArc(center: .zero, radius: 1, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        let t = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width / 2, y: rect.height / 2)
        p.addPath(unit, transform: t)
    }
}
