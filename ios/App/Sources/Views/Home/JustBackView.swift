// Clean Home's "Just back" moment (JustBackView.java): for about an hour after a ride ends, the top area shows it on the
// page itself, no card. A muted "Ride ended 12 minutes ago" centred with a small round X at the right, the distance large
// and centred, the route on a rounded panel in the card colour with a faint dot grid (a green start dot, a white end
// dot, from the phone journal's own GPS fixes), then three tiles: Ride time, Avg speed and Battery with the signed change.
// A tap opens the ride; the X closes it until the next ride. It fills the top area's fixed height: the route panel takes
// what the words and tiles leave and goes when that is too little, then the distance gets smaller (JustBackFit.split).
// Which moment shows, and the recording moment's hold until Just back finds the ride just saved: HomeMomentKeeper.

import SwiftUI
import UIKit
import VoltKit

/// CleanHomeScreen's moment choice over refreshes: HomeMoment.choose, then the recording moment held a moment after its
/// ride stopped (HomeMoment.holdRecording) so Home goes straight to that ride's Just back, never the battery card between.
/// Kept as plain state (not published): Home reads it as it draws.
final class HomeMomentKeeper: ObservableObject {
    private(set) var shown: HomeMoment.Moment = .parked
    /// The ride the recording moment showed, kept after its stop for the hand-off; nil for none.
    private var endedRide: String?
    /// Whether the last choice held the recording moment for the hand-off.
    private(set) var held = false
    /// The moment changes' crossfades (CleanHomeScreen.show).
    private(set) var fade = HomeCrossfade()
    /// Parked to charging and back: Plug in (ChargeTransition.Clean), never a crossfade.
    private(set) var plug = ChargeTransition.Run()
    /// The scooter the top area last showed: a change that comes with another scooter is instant.
    private var scooter: String?
    /// The charging view's last display, for it to fade out with (Android's view keeps its last bind as it goes).
    var lastCharging: ChargingDisplay?

    /// The top area shows `moment` now (ms on a steady clock; `motion`: animations on; `scooter`: whose moments these
    /// are; `level`: the battery's percent). Returns whether a crossfade or Plug in is under way.
    @discardableResult
    func show(_ moment: HomeMoment.Moment, nowMs: Int64, motion: Bool, scooter: String? = nil, level: Double? = nil) -> Bool {
        let previous = fade.shown
        fade.show(moment, nowMs: nowMs, motion: motion)
        fade.finish(nowMs)
        if let previous, previous != moment {
            // Plug in plays on a real change between parked and charging of the same scooter, with animations on (never
            // on Home's first show); any other change settles one under way first (ChargeTransition.Clean.change).
            if HomeCrossfade.plugIn(previous, moment) && motion && scooter == self.scooter {
                plug.change(toCharging: moment == .charging, nowMs: nowMs, level: level)
            } else {
                plug.settle()
            }
        }
        // Animations turned off mid-change: it ends where it was going.
        if !motion { plug.settle() }
        self.scooter = scooter
        return fade.running(nowMs) || plug.animating(nowMs)
    }

    /// When whatever runs now (a crossfade, Plug in with its bay light) is over; the top area draws once more then.
    var busyUntilMs: Int64 {
        max(fade.leaving == nil ? 0 : fade.startMs + MotionTiming.CROSSFADE_MS, plug.active ? plug.endMs : 0)
    }

    /// The moment to show now, and the newest finished ride (Just back's).
    func next(chargingOn: Bool, charging: Bool, recordingOn: Bool, rideOn: Bool, rides: RideController, dismissed: String?,
              now: Int64) -> (moment: HomeMoment.Moment, ride: RideStore.Summary?) {
        let recording = rides.recording
        let ride = rides.rides.first { !$0.active }
        var next = HomeMoment.choose(chargingOn: chargingOn, charging: charging, recordingOn: recordingOn, rideOn: rideOn,
                                     recording: recording, lastRideId: ride?.id, lastRideEndWall: ride?.shownEndWallMs ?? 0,
                                     dismissedId: dismissed, now: now)
        if recording, let id = rides.active?.id { endedRide = id }
        // Only a kept ride's stop holds the moment: the hold follows the ride that stopped (#776 r2).
        let stop = rides.lastStopKept ? rides.lastStopWallMs : -1
        held = !recording && HomeMoment.holdRecording(shown: shown, next: next, endedRide: endedRide, foundRide: ride?.id,
                                                      sinceStopMs: stop < 0 ? -1 : now - stop)
        if held { next = .recording } else if !recording { endedRide = nil }
        shown = next
        return (next, ride)
    }
}

/// The moment itself, filling an area `area` high at `textScale`.
struct JustBackMoment: View {
    let ride: RideStore.Summary
    let area: CGFloat
    let textScale: Float
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(PrefsRegistry.App.homeJustBackDismissed.name) private var dismissed = ""
    @State private var width: CGFloat = 0
    @State private var route: [Float]? = nil
    @State private var routeRide: String? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            if width > 0 {
                TimelineView(.everyMinute) { context in
                    JustBackBody(ride: ride, area: area, width: width, textScale: textScale, units: units,
                                 now: Int64(context.date.timeIntervalSince1970 * 1000), route: routeRide == ride.id ? route : nil,
                                 open: { router.path.append(.rideDetail(ride.id)) }, close: { dismissed = ride.id })
                }
            }
        }
        .frame(height: area, alignment: .top)
        .task(id: ride.id) { await loadRoute(ride.id) }
    }

    /// CleanHomeScreen.loadRoute: the ride's route once, off the main thread, from its phone journal's GPS fixes.
    private func loadRoute(_ id: String) async {
        let url = model.rides.phoneDirectory.appendingPathComponent(id + "-phone.csv")
        // After any phone recorder still finishing that ride has written its last batch (the ride page's loader too).
        let phone = model.rides.phone
        let outline = await Task.detached(priority: .utility) { () -> [Float]? in
            phone?.drain()
            return RouteThumb.read(url)
        }.value
        route = outline
        routeRide = id
    }
}

struct JustBackBody: View {
    let ride: RideStore.Summary
    let area: CGFloat
    let width: CGFloat
    let textScale: Float
    let units: String
    let now: Int64
    let route: [Float]?
    let open: () -> Void
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var s: CGFloat { CGFloat(textScale.isFinite && textScale > 0 ? textScale : 1) }
    private static let em = CGFloat(RecordingFit.LINE_EM)

    var body: some View {
        let minutes = HomeMoment.minutesAgo(lastRideEndWall: ride.shownEndWallMs, now: now)
        let ended = L.justBackEnded(minutes)
        let endedSize = 13.5 * s
        // The ended line: centred clear of the X on both sides; else centred left of the X; else two lines from the left.
        let endedWidth = CGFloat(RecordingMeasure.width(ended, .regular, endedSize))
        let centred = endedWidth <= width - 96, one = endedWidth <= width - 48
        let firstHeight = max(48, endedSize * JustBackBody.em * (one ? 1 : 2))
        // The distance: about 60, growing only a little with large text, smaller only when the area is short.
        let distanceTop = CGFloat(JustBackFit.distanceSp(textScale)) * s
        let distanceFloor = min(distanceTop, CGFloat(JustBackFit.DISTANCE_FLOOR_SP))
        let distanceFull = Int((distanceTop * CGFloat(JustBackFit.DISTANCE_LINE)).rounded())
        let distanceFloorBox = Int((distanceFloor * CGFloat(JustBackFit.DISTANCE_LINE)).rounded())
        let km = ride.distanceKm.flatMap { $0.isFinite ? $0 : nil }
        let distance = km.map { RideText.distance($0, units: units, decimals: 1) }
        let tiles = JustBackTiles(ride: ride, units: units, scale: s, width: width,
                                  maxHeight: area - firstHeight - CGFloat(distanceFloorBox) - CGFloat(JustBackFit.TILES_GAP_DP))
        let room = Int((area - firstHeight - CGFloat(JustBackFit.TILES_GAP_DP) - tiles.height).rounded(.down))
        let split = JustBackFit.split(room, distanceFull: distanceFull, distanceFloor: distanceFloorBox,
                                      minRoute: JustBackFit.MIN_ROUTE_DP, routeGap: JustBackFit.ROUTE_GAP_DP)
        let spokenDistance = distance?.text ?? RecordingFit.DASH
        return VStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Text(ended).font(Saira.fixed(.regular, endedSize)).foregroundStyle(VoltPalette.muted)
                    .lineLimit(one ? 1 : 2).truncationMode(.tail)
                    .multilineTextAlignment(one ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: one ? .center : .leading)
                    .padding(.leading, centred ? 48 : 0).padding(.trailing, 48)
                closeButton
            }
            .frame(width: width, height: firstHeight)
            distanceText(distance, top: distanceTop, floor: distanceFloor, box: CGFloat(split[0]))
                .frame(width: width, height: CGFloat(split[0]))
            if split[1] > 0 {
                JustBackRoute(route: route, panel: scheme == .dark ? VoltPalette.surface : VoltPalette.raised, dark: scheme == .dark)
                    .frame(width: width, height: CGFloat(split[1]))
                    .padding(.top, CGFloat(split[2]))
            }
            tiles.padding(.top, CGFloat(JustBackFit.TILES_GAP_DP))
            Spacer(minLength: 0)
        }
        .frame(width: width, height: area, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-just-back")
        .overlay {
            // The card's one name: the ended line, the distance, what a tap does (the tiles and the X are their own).
            Color.clear.contentShape(Rectangle()).allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel(L.justBackSpoken(minutes, distance: spokenDistance))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open() }
                .accessibilitySortPriority(1)
        }
    }

    /// The distance's size: the largest from its floor to `top` whose line (DISTANCE_LINE of the size) fits the split's
    /// box and whose text fits the width, to a hundredth; the floor when even that doesn't fit.
    static func distanceSize(top: CGFloat, floor: CGFloat, widthAtTop: CGFloat, width: CGFloat, box: CGFloat) -> CGFloat {
        let byWidth: CGFloat = widthAtTop <= width ? top : (top * width / max(1, widthAtTop) * 100).rounded(.down) / 100
        let byHeight: CGFloat = (box / CGFloat(JustBackFit.DISTANCE_LINE) * 100).rounded(.down) / 100
        return max(floor, min(top, byWidth, byHeight))
    }

    private var closeButton: some View {
        Button(action: close) {
            ZStack {
                Circle().fill(scheme == .dark ? VoltPalette.surface : VoltPalette.raised)
                    .frame(width: CGFloat(JustBackFit.CLOSE_DISC_DP), height: CGFloat(JustBackFit.CLOSE_DISC_DP))
                VoltLineIcon(key: "close", size: 13).foregroundStyle(VoltPalette.muted)
            }
            .frame(width: 48, height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.justBackClose)
        .accessibilityIdentifier("home-just-back-close")
    }

    /// The distance's numbers large, the rest (its unit, a second unit) at 0.4 of it, in the text colour; shrunk to its
    /// width and to the line box the split gave it, down to its floor (Android's uniform auto-size, which fits both).
    private func distanceText(_ value: RideFormatted?, top: CGFloat, floor: CGFloat, box: CGFloat) -> some View {
        let text = value ?? RideFormatted.whole(RecordingFit.DASH)
        let wide = JustBackMeasure.width(text, size: top, ratio: CGFloat(JustBackFit.DISTANCE_UNIT_RATIO))
        let size = JustBackBody.distanceSize(top: top, floor: floor, widthAtTop: wide, width: width, box: box)
        return JustBackMeasure.styled(text, size: size, ratio: CGFloat(JustBackFit.DISTANCE_UNIT_RATIO))
            .foregroundColor(VoltPalette.text)
            .lineLimit(1)
            .accessibilityHidden(true)
    }
}

/// Just back's measuring and styling: numbers at full size, everything else (units, the percent sign) at `ratio`.
enum JustBackMeasure {
    static func pieces(_ value: RideFormatted) -> [(text: String, number: Bool)] {
        let units = Array(value.text.utf16)
        var marks = [Bool](repeating: false, count: units.count)
        var i = 0
        while i + 1 < value.numberRanges.count {
            let from = max(0, min(units.count, value.numberRanges[i])), to = max(from, min(units.count, value.numberRanges[i + 1]))
            for k in from..<to { marks[k] = true }
            i += 2
        }
        var out: [(String, Bool)] = []
        guard !units.isEmpty else { return out }
        var start = 0
        for k in 1...units.count where k == units.count || marks[k] != marks[start] {
            out.append((String(utf16CodeUnits: Array(units[start..<k]), count: k - start), marks[start]))
            start = k
        }
        // A value with no number ranges (a dash, a plain value) is all large.
        return value.numberRanges.isEmpty ? [(value.text, true)] : out
    }

    static func width(_ value: RideFormatted, size: CGFloat, ratio: CGFloat) -> CGFloat {
        var total: CGFloat = 0
        for p in pieces(value) { total += CGFloat(RecordingMeasure.width(p.text, .bold, p.number ? size : size * ratio)) }
        return total + 2
    }

    static func styled(_ value: RideFormatted, size: CGFloat, ratio: CGFloat) -> Text {
        var out = Text("")
        for p in pieces(value) { out = out + Text(p.text).font(Saira.fixed(.bold, p.number ? size : size * ratio)) }
        return out
    }
}

/// The three tiles (JustBackView.Tiles and Cell): three in a row while every name fits a third whole in two lines, else
/// two in a row with Battery spanning the second row, then the same with the tight padding, else three with a too-wide
/// name on one line (TileFit.layout). One value size for the row (JustBackFit.rowValueSize), the speed's first unit alone
/// where both don't fit at the floor.
struct JustBackTiles: View {
    struct Cell { let name: String; let full: RideFormatted?; let shorter: RideFormatted?; let spoken: String? }

    let cells: [Cell]
    let scale: CGFloat
    let width: CGFloat
    let layout: TileFit.Layout
    let valueSize: CGFloat
    let nameScale: CGFloat
    let height: CGFloat
    private static let gap: CGFloat = 8, sidePad: CGFloat = 10, padding: CGFloat = 9, tightPadding: CGFloat = 4, valueGap: CGFloat = 4

    init(ride: RideStore.Summary, units: String, scale: CGFloat, width: CGFloat, maxHeight: CGFloat) {
        self.scale = scale
        self.width = width
        let duration: RideFormatted? = ride.shownElapsedMs > 0 ? RideFormatted.whole(L.justBackRideTimeValue(ride.shownElapsedMs)) : nil
        let average = RideAverages.speedKmh(ride)
        let change = JustBackFit.signedChange(ride.batteryDropPercent)
        let made: [Cell] = [
            Cell(name: L.justBackRideTime, full: duration, shorter: nil, spoken: ride.shownElapsedMs > 0 ? L.justBackRideTimeSpoken(ride.shownElapsedMs) : nil),
            Cell(name: L.justBackAvgSpeed, full: average.map { RideText.speed($0, units: units) },
                 shorter: average.flatMap { units == "dual" ? RideText.speed($0, units: "mi") : nil }, spoken: average.map { RideText.speed($0, units: units).text }),
            Cell(name: L.justBackBattery, full: change.map { RideFormatted.whole(L.percentText($0)) }, shorter: nil,
                 spoken: change.map { L.percentText($0) })]
        cells = made
        let rowWidth = width
        let nameFull = CGFloat(JustBackFit.NAME_SP) * scale
        let third = (width - 2 * JustBackTiles.gap) / 3
        let room = third - 2 * JustBackTiles.sidePad
        let names = made.map(\.name)
        let fullWidths = names.map { RecordingMeasure.width($0, .regular, nameFull) }
        let share = CGFloat(JustBackFit.nameScale(fullWidths, room: Float(room - 1), fullSp: Float(nameFull), floorSp: Float(12 * scale)))
        nameScale = share
        let nameSize = nameFull * share
        let measure = { (t: String) in Double(RecordingMeasure.width(t, .regular, nameSize)) }
        let valueTop = CGFloat(JustBackFit.VALUE_SP) * scale
        let valueFloor = min(valueTop, 12 * scale)
        let rowSize = { (count: Int) -> CGFloat in
            var fits: [Float] = []
            for (i, cell) in made.enumerated() {
                let w = JustBackTiles.cellWidth(i, count, rowWidth) - 2 * JustBackTiles.sidePad
                fits.append(JustBackTiles.fitSize(cell, top: valueTop, floor: valueFloor, room: w))
            }
            return CGFloat(JustBackFit.rowValueSize(Float(valueTop), fits))
        }
        let heightAt = { (count: Int, tight: Bool) -> CGFloat in
            let pad = tight ? JustBackTiles.tightPadding : JustBackTiles.padding, vgap = tight ? 0 : JustBackTiles.valueGap
            var rows: [CGFloat] = [], row: CGFloat = 0
            for (i, cell) in made.enumerated() {
                let w = JustBackTiles.cellWidth(i, count, rowWidth) - 2 * JustBackTiles.sidePad
                let lines = JustBackTiles.lines(cell.name, measure, Double(w))
                row = max(row, 2 * pad + CGFloat(lines) * nameSize * CGFloat(RecordingFit.LINE_EM) + vgap + (valueTop * 1.25).rounded())
                let ends = count == 3 ? i == made.count - 1 : i % 2 == 1 || i == made.count - 1
                if ends { rows.append(row); row = 0 }
            }
            return rows.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * JustBackTiles.gap
        }
        var chosen = TileFit.Layout.three
        if TileFit.columns(names, width: measure, thirdRoom: Double(room), nameLines: 2) != 3 {
            chosen = TileFit.layout(names, width: measure, thirdRoom: Double(room), nameLines: 2, twoRowHeight: Double(heightAt(2, false)),
                                    tightHeight: Double(heightAt(2, true)), room: Double(maxHeight))
        }
        layout = chosen
        let count = chosen == .two || chosen == .twoTight ? 2 : 3
        valueSize = rowSize(count)
        height = heightAt(count, chosen == .twoTight)
    }

    /// What VoiceOver reads for a tile: its name and value, or for a dash its name and "no reading"
    /// (riding_reading_spoken_none).
    static func spoken(_ cell: Cell, shown: Bool) -> String {
        guard shown else { return TextCatalog.string("riding_reading_spoken_none", cell.name) }
        return cell.spoken.map { TextCatalog.string("riding_reading_spoken", cell.name, $0) } ?? cell.name
    }

    static func cellWidth(_ i: Int, _ count: Int, _ width: CGFloat) -> CGFloat {
        let spans = count != 3 && i == 2
        return max(0, spans ? width : (width - CGFloat(count - 1) * gap) / CGFloat(count))
    }

    /// TileFit.nameLines then the greedy wrap's line count (at most two).
    static func lines(_ name: String, _ width: (String) -> Double, _ room: Double) -> Int {
        let most = TileFit.nameLines(name, width: width, room: room, nameLines: 2)
        return most == 1 || TileFit.fits(name, width: width, room: room, maxLines: 1) ? 1 : 2
    }

    /// Cell.fitSize: the full value's fit, else its short rung's, else the floor.
    static func fitSize(_ cell: Cell, top: CGFloat, floor: CGFloat, room: CGFloat) -> Float {
        func fit(_ v: RideFormatted?) -> Float {
            guard let v else { return Float(top) }
            let wide = JustBackMeasure.width(v, size: top, ratio: CGFloat(JustBackFit.VALUE_UNIT_RATIO))
            return JustBackFit.valueSize(Float(top), floor: Float(floor), widthAtTop: Float(wide), room: Float(room))
        }
        var size = fit(cell.full)
        if size < 0, cell.shorter != nil { size = fit(cell.shorter) }
        return size < 0 ? Float(floor) : size
    }

    var body: some View {
        let count = layout == .two || layout == .twoTight ? 2 : 3
        let tight = layout == .twoTight
        let rows: [[Int]] = count == 3 ? [[0, 1, 2]] : [[0, 1], [2]]
        VStack(spacing: JustBackTiles.gap) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: JustBackTiles.gap) {
                    ForEach(row, id: \.self) { i in tile(i, count: count, tight: tight) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private func tile(_ i: Int, count: Int, tight: Bool) -> some View {
        let cell = cells[i]
        let w = JustBackTiles.cellWidth(i, count, width)
        let room = w - 2 * JustBackTiles.sidePad
        let nameSize = CGFloat(JustBackFit.NAME_SP) * scale * nameScale
        let ratio = CGFloat(JustBackFit.VALUE_UNIT_RATIO)
        let pick: RideFormatted? = {
            guard let full = cell.full else { return nil }
            if let shorter = cell.shorter, JustBackMeasure.width(full, size: valueSize, ratio: ratio) > room { return shorter }
            return full
        }()
        let measure = { (t: String) in Double(RecordingMeasure.width(t, .regular, nameSize)) }
        let lines = TileFit.nameLines(cell.name, width: measure, room: Double(room), nameLines: 2)
        let pad = tight ? JustBackTiles.tightPadding : JustBackTiles.padding
        return VStack(alignment: .leading, spacing: 0) {
            Text(cell.name).font(Saira.fixed(.regular, nameSize)).foregroundStyle(VoltPalette.muted)
                .lineLimit(lines).truncationMode(.tail).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: tight ? 0 : JustBackTiles.valueGap)
            Group {
                if let pick {
                    JustBackMeasure.styled(pick, size: valueSize, ratio: ratio).foregroundColor(VoltPalette.text)
                } else {
                    Text(RecordingFit.DASH).font(Saira.fixed(.bold, valueSize)).foregroundColor(VoltPalette.text.opacity(0.6))
                }
            }
            .lineLimit(1).truncationMode(.tail)
            .frame(height: (CGFloat(JustBackFit.VALUE_SP) * scale * 1.25).rounded(), alignment: .bottomLeading)
        }
        .padding(.horizontal, JustBackTiles.sidePad).padding(.vertical, pad)
        .frame(width: w, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(JustBackTiles.spoken(cell, shown: pick != nil))
    }
}

/// The route panel (JustBackView.RouteView, its plain panel): the card colour with a faint dot grid every 14, 12 in from
/// the edges; the route's outline fitted inside an inset of up to 18, a 4 pt accent line with round joins, a green start
/// dot and a white end dot (the text colour on the light panel), each ringed in the panel's colour; with no route, the
/// route icon. Decorative for VoiceOver.
struct JustBackRoute: View {
    let route: [Float]?
    let panel: Color
    let dark: Bool
    private static let gridStep: CGFloat = 14, gridInset: CGFloat = 12, ring: CGFloat = 7

    var body: some View {
        Canvas { context, size in
            guard size.height >= CGFloat(JustBackFit.MIN_ROUTE_DP) else { return }
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 20, style: .circular), with: .color(panel))
            var grid = Path()
            let dot: CGFloat = 1
            var y = JustBackRoute.gridInset
            while y <= size.height - JustBackRoute.gridInset + 0.5 {
                var x = JustBackRoute.gridInset
                while x <= size.width - JustBackRoute.gridInset + 0.5 {
                    grid.addEllipse(in: CGRect(x: x - dot, y: y - dot, width: 2 * dot, height: 2 * dot))
                    x += JustBackRoute.gridStep
                }
                y += JustBackRoute.gridStep
            }
            context.fill(grid, with: .color(VoltPalette.muted.opacity(70.0 / 255)))
            guard let route, route.count >= 4 else { return }
            let inset = min(18, size.height / 5)
            let w = size.width - 2 * inset, h = size.height - 2 * inset
            guard w > 0, h > 0 else { return }
            let rw = CGFloat(route[0]), rh = CGFloat(route[1])
            var scale = min(w / max(1e-4, rw), h / max(1e-4, rh))
            if rw < 1e-4 && rh < 1e-4 { scale = 0 }
            let ox = inset + (w - rw * scale) / 2, oy = inset + (h - rh * scale) / 2
            let start = CGPoint(x: ox + CGFloat(route[2]) * scale, y: oy + CGFloat(route[3]) * scale)
            let end = CGPoint(x: ox + CGFloat(route[route.count - 2]) * scale, y: oy + CGFloat(route[route.count - 1]) * scale)
            if route.count > 4 && scale > 0 {
                var line = Path()
                line.move(to: start)
                var i = 4
                while i + 1 < route.count { line.addLine(to: CGPoint(x: ox + CGFloat(route[i]) * scale, y: oy + CGFloat(route[i + 1]) * scale)); i += 2 }
                context.stroke(line, with: .color(VoltPalette.accent), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            let together = hypot(end.x - start.x, end.y - start.y) < 10
            func disc(_ c: CGPoint, _ r: CGFloat, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            }
            disc(start, JustBackRoute.ring, panel)
            disc(end, JustBackRoute.ring, panel)
            disc(end, 5, dark ? .white : VoltPalette.text)
            disc(start, together ? 3 : 5, VoltPalette.ok)
        }
        .overlay {
            if route?.count ?? 0 < 4 {
                VoltLineIcon(key: "route", size: 22).foregroundStyle(VoltPalette.muted.opacity(140.0 / 255))
            }
        }
        .accessibilityHidden(true)
    }
}
