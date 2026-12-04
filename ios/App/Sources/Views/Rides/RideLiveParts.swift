// The Ride page's own pieces, as RidesScreen draws them: its line glyphs (RidesScreen.glyph, Ui.drawIcon for the rest),
// a button's icon beside its words (iconize), the live card's phone-sensor icons (refreshSensorIcons), the recording's
// Notes sheet (recordingNotes) and the page's two tiles (rideTile).

import SwiftUI
import VoltKit

/// RidesScreen.glyph: the Ride page's own line icons, drawn with a 2 dp stroke in a 24-unit box; any other key is
/// Android's shared set (VoltLineIcon).
struct RideGlyph: View {
    let key: String
    var size: CGFloat

    static let local: Set<String> = ["record", "stop", "note", "compare", "pin", "layers", "motion", "map", "fit", "center", "minus",
                                     "plus", "wave"]

    /// Whether a key is drawn as Android draws it (RidesScreen's own set or Ui's), not VoltLineIcon's circle stand-in.
    static func draws(_ key: String) -> Bool { local.contains(key) || VoltLineIcon.drawn.contains(key) }

    var body: some View {
        if RideGlyph.local.contains(key) {
            Canvas { context, canvas in RideGlyph.draw(key, in: &context, side: min(canvas.width, canvas.height)) }
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            VoltLineIcon(key: key, size: size)
        }
    }

    static func draw(_ key: String, in context: inout GraphicsContext, side: CGFloat) {
        context.scaleBy(x: side / 24, y: side / 24)
        var strokes = Path(), fills = Path()
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            strokes.move(to: CGPoint(x: x1, y: y1)); strokes.addLine(to: CGPoint(x: x2, y: y2))
        }
        func poly(_ points: [(CGFloat, CGFloat)], close: Bool = false) {
            strokes.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            if close { strokes.closeSubpath() }
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r) }
        switch key {
        case "record":
            strokes.addEllipse(in: circle(12, 12, 8.5)); fills.addEllipse(in: circle(12, 12, 4.5))
        case "stop":
            fills.addRoundedRect(in: CGRect(x: 5.5, y: 5.5, width: 13, height: 13), cornerSize: CGSize(width: 2.5, height: 2.5))
        case "note":
            poly([(6, 3), (14, 3), (19, 8), (19, 21), (6, 21)], close: true)
            poly([(14, 3), (14, 8), (19, 8)]); line(9, 12.5, 16, 12.5); line(9, 16.5, 14, 16.5)
        case "compare":
            line(8, 20, 8, 4); poly([(4, 8), (8, 4), (12, 8)]); line(16, 4, 16, 20); poly([(12, 16), (16, 20), (20, 16)])
        case "pin":
            strokes.move(to: CGPoint(x: 12, y: 21.5))
            strokes.addCurve(to: CGPoint(x: 5, y: 9.5), control1: CGPoint(x: 8, y: 17), control2: CGPoint(x: 5, y: 13.5))
            // arcTo(RectF(5, 2.5, 19, 16.5), 180, 180): the upper half of the circle round (12, 9.5), left to right.
            strokes.addArc(center: CGPoint(x: 12, y: 9.5), radius: 7, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            strokes.addCurve(to: CGPoint(x: 12, y: 21.5), control1: CGPoint(x: 19, y: 13.5), control2: CGPoint(x: 16, y: 17))
            strokes.closeSubpath()
            strokes.addEllipse(in: circle(12, 9.5, 2.6))
        case "layers":
            poly([(12, 3), (21, 8), (12, 13), (3, 8)], close: true)
            poly([(3, 12.5), (12, 17.5), (21, 12.5)]); poly([(3, 16.5), (12, 21.5), (21, 16.5)])
        case "motion":
            strokes.addRoundedRect(in: CGRect(x: 8, y: 3, width: 8, height: 18), cornerSize: CGSize(width: 2, height: 2))
            line(4, 8, 4, 16); line(20, 8, 20, 16)
        case "map":
            poly([(3, 6), (9, 4), (15, 6), (21, 4), (21, 18), (15, 20), (9, 18), (3, 20)], close: true)
            line(9, 4, 9, 18); line(15, 6, 15, 20)
        case "fit":
            poly([(4, 9), (4, 4), (9, 4)]); poly([(15, 4), (20, 4), (20, 9)]); poly([(20, 15), (20, 20), (15, 20)]); poly([(9, 20), (4, 20), (4, 15)])
        case "center":
            strokes.addEllipse(in: circle(12, 12, 6)); strokes.addEllipse(in: circle(12, 12, 2))
            line(12, 2, 12, 6); line(12, 18, 12, 22); line(2, 12, 6, 12); line(18, 12, 22, 12)
        case "minus":
            line(5, 12, 19, 12)
        case "plus":
            line(12, 5, 12, 19); line(5, 12, 19, 12)
        case "wave":
            poly([(2, 12), (6, 12), (9, 6), (13, 18), (16, 10), (18, 12), (22, 12)])
        default:
            break
        }
        context.fill(fills, with: .foreground)
        context.stroke(strokes, with: .foreground, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

/// RidesScreen.glyphSquare: a row's 34 dp square (10 dp corners, the page colour in dark mode, raised in light) with its
/// 18 dp glyph in the accent.
struct RideGlyphSquare: View {
    let key: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RideGlyph(key: key, size: 18)
            .foregroundStyle(VoltPalette.accent)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
            .accessibilityHidden(true)
    }
}

/// RidesScreen.iconize: a 17 dp icon 8 dp before a button's words, in the words' colour.
struct RideIconLabel: View {
    let title: String
    let glyph: String

    var body: some View {
        HStack(spacing: 8) {
            RideGlyph(key: glyph, size: 17)
            Text(title)
        }
    }
}

/// The live card's phone-sensor icons (RidesScreen.sensorIcons): GPS, barometer and motion, 18 dp each, 8 dp apart, green
/// while live, orange while lost or missing, grey while off; read together as the phone-sensor status.
struct RideSensorIconsView: View {
    let flags: Set<PhoneRideRecorderCore.StatusFlag>
    let motionArriving: Bool

    var body: some View {
        let tones = RideSensorIcons.tones(flags, motionArriving: motionArriving)
        HStack(spacing: 8) {
            RideGlyph(key: "pin", size: 18).foregroundStyle(RideSensorIconsView.color(tones.gps))
            RideGlyph(key: "wave", size: 18).foregroundStyle(RideSensorIconsView.color(tones.barometer))
            RideGlyph(key: "motion", size: 18).foregroundStyle(RideSensorIconsView.color(tones.motion))
        }
        .padding(.trailing, 8)
        .frame(minHeight: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RideSensorIcons.status(flags))
        .accessibilityIdentifier("ride-sensor-icons")
    }

    /// Ui.ok, Ui.orange and Ui.dim.
    static func color(_ tone: RideSensorIcons.Tone) -> Color {
        switch tone {
        case .ok: return VoltPalette.ok
        case .orange: return RidingColors.orange
        case .dim: return RidingColors.dim
        }
    }
}

/// The ride the Notes sheet was opened for (recordingNotes keeps the summary it opened with).
struct NotesTarget: Identifiable {
    let ride: RideStore.Summary
    var id: String { ride.id }
}

/// RidesScreen.recordingNotes: "Notes for <name>", the notes box (3 to 8 lines, the hint "Mode, route, load…") and Cancel
/// or Save notes. Save writes only while the same ride records ("Ride ended · notes not saved" otherwise).
struct RideNotesSheet: View {
    let ride: RideStore.Summary
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(ride: RideStore.Summary, save: @escaping (String) -> Void) {
        self.ride = ride
        self.save = save
        _text = State(initialValue: ride.notes)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // dialogBody: the title 20 sp bold, 14 dp under it.
                Text(ride.label.isEmpty ? L.rideNotesTitleUnnamed : L.rideNotesTitle(ride.label))
                    .font(VoltType.notesTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 14)
                // RidesScreen.input: 16 sp on the page colour, an outline, 14 dp corners, 16 / 14 dp inside.
                TextField(L.rideNotesHint, text: $text, axis: .vertical)
                    .lineLimit(3...8)
                    .font(VoltType.notesInput.font)
                    .foregroundStyle(VoltPalette.text)
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(minHeight: 52, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.background))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .accessibilityIdentifier("ride-notes-input")
                HStack(spacing: 12) {
                    Button(L.cancel) { dismiss() }.buttonStyle(VoltSecondaryButtonStyle())
                    Button(L.rideNotesSave) { dismiss(); save(text) }.buttonStyle(VoltPrimaryButtonStyle())
                        .accessibilityIdentifier("ride-notes-save")
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
        }
        .background(VoltPalette.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }
}

/// One of the Ride page's two tiles (RidesScreen.rideTile): a 24 dp glyph over its name (15 sp bold, 10 dp below), on a
/// rounded fill (18 dp corners), 12 dp in at the sides and 14 dp above and below, 80 dp tall at least; the whole tile
/// one button. The two sit side by side at equal width and equal height (each fills the row's height).
struct RideTile<Name: View>: View {
    let glyph: String
    let glyphColor: Color
    let fill: Color
    @ViewBuilder let name: Name

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RideGlyph(key: glyph, size: 24).foregroundStyle(glyphColor)
            name
        }
        .padding(.horizontal, CGFloat(RideTile.padDp)).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minHeight: 80)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(fill))
        .contentShape(Rectangle())
    }

    /// RideRecordTile.PAD_DP.
    static var padDp: Int { 12 }
}

/// The sensor icons fed by the phone's sensors as they change.
struct LiveSensorIcons: View {
    @ObservedObject var phone: PhoneSensors
    var body: some View { RideSensorIconsView(flags: phone.flags, motionArriving: phone.motionArriving) }
}

/// RidesScreen.RecordingDot: a 15 dp disc of the accent at 80/255 with a solid accent centre at 60% of its radius.
struct RideRecordingDot: View {
    var body: some View {
        ZStack {
            Circle().fill(VoltPalette.accent.opacity(80.0 / 255))
            Circle().fill(VoltPalette.accent).scaleEffect(0.6)
        }
        .frame(width: 15, height: 15)
        .accessibilityHidden(true)
    }
}

/// RidesScreen.pill: 11.5 sp semibold in its colour, 9 / 3 dp inside, on the colour at 46/255 (dark) or 36/255 (light);
/// the live card's chips are 28 dp tall at least.
struct RideLivePill: View {
    let text: String
    var color: Color = RideColors.orange
    var minHeight: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text).font(VoltType.ridePill.font).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .frame(minHeight: minHeight)
            .background(Capsule().fill(color.opacity((scheme == .dark ? 46.0 : 36.0) / 255)))
    }
}

/// RidesScreen.Flow: children left to right, wrapping to a new line 6 dp down when one doesn't fit; 6 dp apart.
struct RideFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

/// RidesScreen.styleActiveCard: a top-left to bottom-right gradient from the surface tinted 14% (dark) or 7% (light)
/// toward the accent into the plain surface by the middle, 20 dp corners, and a 1 dp border of the accent at 90/255,
/// or the danger colour at 160/255 while the recording has an error.
struct LiveCardBackground: View {
    let error: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let dark = scheme == .dark
        let surface = dark ? VoltPalette.surfaceHex.dark : VoltPalette.surfaceHex.light
        let accent: UInt32 = dark ? 0xE32B2F : 0xD3252A
        let tint = Color(uiColor: UIColor(hex: LiveCardBackground.blend(surface, accent, dark ? 0.14 : 0.07)))
        shape.fill(LinearGradient(stops: [.init(color: tint, location: 0), .init(color: VoltPalette.surface, location: 0.5),
                                          .init(color: VoltPalette.surface, location: 1)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder((error ? RidingColors.danger : VoltPalette.accent).opacity((error ? 160.0 : 90.0) / 255),
                                        lineWidth: 1))
    }

    /// RidesScreen.blend: each channel moved `fraction` of the way from a to b, truncated.
    static func blend(_ a: UInt32, _ b: UInt32, _ fraction: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            return UInt32(Int(x + (y - x) * fraction)) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

extension VoltType {
    /// RidesScreen.pill: 11.5 sp semibold.
    static let ridePill = VoltTypeSpec(.semibold, 11.5, .caption)
    /// The live card's title (14 sp bold), its time (30 sp bold) and its stats' values (21 sp bold).
    static let liveTitle = VoltTypeSpec(.bold, 14, .subheadline)
    static let liveClock = VoltTypeSpec(.bold, 30, .title)
    static let liveValue = VoltTypeSpec(.bold, 21, .title2)
    /// rideTile's name: 15 sp bold.
    static let rideTileName = VoltTypeSpec(.bold, 15, .body)
    /// recordingNotes' dialog title (dialogBody: 20 sp bold) and its notes box (input: 16 sp).
    static let notesTitle = VoltTypeSpec(.bold, 20, .title3)
    static let notesInput = VoltTypeSpec(.regular, 16, .body)
}
