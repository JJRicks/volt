// The chips (RidingScreen's ChipRow and ChipColumn): measured once on each chip's widest value (its figures as 8s, the
// font's widest), fitted by RidingChipFit with one rung for the whole row and hidden only from the end, and the fit
// latched for the width, text size and layout until riding mode is left or the layout edited, so nothing reshuffles
// while riding (RidingModel.chipFit).

import SwiftUI
import UIKit
import VoltKit

enum RidingChipMeasure {
    static let gap = 8
    // Android's Chip: value 17 sp, name 15 sp, 40 dp tall, 14 dp before and 16 after (6 when tight), 18 dp icons 6 dp off.
    static let valueSize: CGFloat = 17
    static let nameSize: CGFloat = 15
    static let padding: CGFloat = 14
    static let endPadding: CGFloat = 16
    static let tightPadding: CGFloat = 6
    static let icon: CGFloat = 18
    static let iconGap: CGFloat = 6
    static let height: CGFloat = 40

    static func font(_ weight: Saira.Weight, _ size: CGFloat, _ typeSize: DynamicTypeSize, cap: CGFloat = RidingType.LABEL_CAP) -> UIFont {
        RidingType.uiFont(weight, size, typeSize, cap: cap)
    }

    /// The room the "?" takes after a chip's value: a gap and the circle, sized from the chip's name (Chip.cueRoom).
    static func cueRoom(_ typeSize: DynamicTypeSize, cap: CGFloat = RidingType.LABEL_CAP) -> CGFloat {
        RidingType.size(nameSize, typeSize, cap: cap) + iconGap
    }

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// A chip carrying the "?" measures again when it shows or goes (Chip.learning resets its widths).
    static func learningKey(_ chips: [RidingShown]) -> String { chips.contains { $0.learning != .NONE } ? "|learning" : "" }

    /// The widest a value can draw: every figure as 8.
    static func widest(_ text: String) -> String {
        String(text.map { $0.isNumber ? "8" : $0 })
    }

    /// Drive mode's badge letter spacing at the full rung (Chip.MODE_SPACING: 0.06 em), none below it.
    static let modeSpacing: CGFloat = 0.06
    static func modeKern(_ mode: Bool, rung: Int, size: CGFloat) -> CGFloat { mode && rung == RidingChipFit.FULL ? modeSpacing * size : 0 }

    /// What sits before a chip's value (Chip.useRung): a chip that names itself (RidingLayout.chipNamesItself: drive mode,
    /// battery temperature, the clock) shows its icon above the NO_ICONS rung and never a name; any other chip shows its
    /// icon at the icon step only where the icon is narrower than every short name (Chip.iconAt), else the name at its step.
    enum Mark: Equatable { case none, icon(String), name(String) }

    static func mark(_ c: RidingShown, content: String?, rung: Int, step: Int, nameFont: UIFont) -> Mark {
        if RidingLayout.chipNamesItself(content) {
            // Drive mode's chip is the scooter's red badge: no icon (Chip's iconKey is null for it).
            guard content != RidingLayout.DRIVE_MODE, let icon = c.icon, rung < RidingChipFit.NO_ICONS else { return .none }
            return .icon(icon)
        }
        guard step >= 0, !c.rungs.isEmpty else { return .none }
        let name = c.rungs[min(step, c.rungs.count - 1)]
        if step == RidingChipFit.NAME_ICON, let icon = c.icon, self.icon < width(name, nameFont) { return .icon(icon) }
        return .name(name)
    }

    /// One chip's width at a rung and name step (Chip.measureWidth): padding, its mark and gap, and its widest value.
    /// `samples`: the chip's widest values (RidingChipSamples), measured with the value on show; the widest one counts.
    static func width(_ c: RidingShown, content: String?, rung: Int, step: Int, _ typeSize: DynamicTypeSize, samples: [String] = [],
                      cap: CGFloat = RidingType.LABEL_CAP) -> Int {
        let valueFont = font(.bold, valueSize, typeSize, cap: cap), nameFont = font(.medium, nameSize, typeSize, cap: cap)
        let mode = content == RidingLayout.DRIVE_MODE
        let kern = modeKern(mode, rung: rung, size: valueFont.pointSize)
        let shown = [c.prefix + c.main + c.fraction + c.suffix] + samples
        var value = shown.map { width(widest($0), valueFont, kern: kern) }.max() ?? 0
        // Still learning: the dash and its "?" must fit too (a chip sized from its widest values almost always has it;
        // Chip.measureWidth, council 2.0.8 P3).
        if c.learning != .NONE { value = max(value, width(RidingShownFormat.noValue, valueFont) + cueRoom(typeSize, cap: cap)) }
        let ends = rung == RidingChipFit.TIGHT ? tightPadding * 2 : padding + endPadding
        let mark: CGFloat
        switch self.mark(c, content: content, rung: rung, step: step, nameFont: nameFont) {
        case .none: mark = 0
        case .icon: mark = icon + iconGap
        case .name(let name): mark = width(name, nameFont) + iconGap
        }
        return Int(ceil(ends + mark + value))
    }

    static func width(_ text: String, _ font: UIFont, kern: CGFloat) -> CGFloat {
        kern == 0 ? width(text, font) : ceil((text as NSString).size(withAttributes: [.font: font, .kern: kern]).width)
    }

    /// One chip's widths at each rung (RidingChipFit's rows: rung by chip), at each rung's own name step.
    static func widths(_ chips: [RidingShown], contents: [String?] = [], _ typeSize: DynamicTypeSize, samples: [[String]] = [],
                       cap: CGFloat = RidingType.LABEL_CAP) -> [[Int]] {
        (0..<RidingChipFit.RUNGS).map { rung in
            chips.indices.map { i in
                width(chips[i], content: i < contents.count ? contents[i] : nil, rung: rung, step: RidingChipFit.nameStep(rung), typeSize,
                      samples: i < samples.count ? samples[i] : [], cap: cap)
            }
        }
    }

    /// A chip's marks for RidingChipFit (Chip.marks): its full name, short name and icon; a chip that names itself, its icon.
    static func marks(_ c: RidingShown, content: String?) -> [String?]? {
        let icon = RidingChipFit.iconMark(content == RidingLayout.DRIVE_MODE ? nil : c.icon)
        if RidingLayout.chipNamesItself(content) || c.rungs.isEmpty { return [nil, nil, icon] }
        return [c.rungs[0], c.rungs[c.rungs.count - 1], icon]
    }

    /// The tallest a chip draws at this text size: its line and 4 pt either side, never under 40 (Chip.heightAt).
    static func height(_ typeSize: DynamicTypeSize, cap: CGFloat = RidingType.LABEL_CAP) -> CGFloat {
        let line = max(font(.bold, valueSize, typeSize, cap: cap).lineHeight, font(.medium, nameSize, typeSize, cap: cap).lineHeight)
        return max(height, ceil(line) + 8)
    }
}

struct RidingChipRow: View {
    @ObservedObject var model: RidingModel
    let spots: [String]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap

    private var contents: [String] {
        spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.filter { model.snapshot.readings[$0] != nil }
    }

    var body: some View {
        let shownContents = contents
        let list = shownContents.compactMap { model.snapshot.readings[$0] }
        if list.isEmpty { EmptyView() } else {
            GeometryReader { g in
                let fit = model.chipFit(key: "row|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)|\(labelCap)\(RidingChipMeasure.learningKey(list))") {
                    RidingChipFit.choose(RidingChipMeasure.widths(list, contents: shownContents, typeSize, samples: shownContents.map(model.chipSamples),
                                                                  cap: labelCap),
                                         gap: RidingChipMeasure.gap, room: Int(g.size.width))
                }
                HStack(spacing: CGFloat(RidingChipMeasure.gap)) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                        if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, content: shownContents[i], rung: fit.rung) }
                    }
                }
            }
            .frame(height: RidingChipMeasure.height)
        }
    }
}

struct RidingChipColumn: View {
    @ObservedObject var model: RidingModel
    let spots: [String]
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap

    var body: some View {
        let shownContents = spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.filter { model.snapshot.readings[$0] != nil }
        let list = shownContents.compactMap { model.snapshot.readings[$0] }
        GeometryReader { g in
            let room = Int(g.size.width)
            let samples = shownContents.map(model.chipSamples)
            let follows = Self.follows(list, contents: shownContents, typeSize, samples: samples, room: room, cap: labelCap)
            let key = "column|\(spots.joined(separator: ","))|\(room)|\(typeSize)|\(labelCap)\(RidingChipMeasure.learningKey(list))\(Self.followKey(list, follows))"
            let fit = model.chipFit(key: key) {
                Self.fit(list, contents: shownContents, typeSize, samples: samples, follows: follows, room: room, cap: labelCap)
            }
            VStack(alignment: .trailing, spacing: CGFloat(RidingChipMeasure.gap)) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                    if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, content: shownContents[i], rung: fit.rung) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: 220)
    }

    /// The chips whose widest value can't fit the column even alone at the tightest rung (Range at this pace's "Almost
    /// empty" beside the speed): each follows the value on show, as every chip once did, instead of never showing; the
    /// others stay sized from their widest values (RidingScreen.fitColumn, Android a0acc718).
    static func follows(_ list: [RidingShown], contents: [String?] = [], _ typeSize: DynamicTypeSize, samples: [[String]], room: Int,
                        cap: CGFloat = RidingType.LABEL_CAP) -> [Bool] {
        let tight = RidingChipMeasure.widths(list, contents: contents, typeSize, samples: samples, cap: cap)[RidingChipFit.TIGHT]
        return tight.map { $0 > room }
    }

    /// A following chip's value in the latch key: it's fitted again when its value changes (Android measures it each time).
    static func followKey(_ list: [RidingShown], _ follows: [Bool]) -> String {
        let values = list.indices.filter { follows[$0] }.map { "\($0)=" + list[$0].prefix + list[$0].main + list[$0].fraction + list[$0].suffix }
        return values.isEmpty ? "" : "|follows:" + values.joined(separator: "\u{1}")
    }

    /// The column's fit: a following chip measured on the value it shows, the rest on their widest values.
    static func fit(_ list: [RidingShown], contents: [String?] = [], _ typeSize: DynamicTypeSize, samples: [[String]], follows: [Bool],
                    room: Int, cap: CGFloat = RidingType.LABEL_CAP) -> RidingChipFit {
        let steady = list.indices.map { i in i < follows.count && follows[i] ? [] : i < samples.count ? samples[i] : [] }
        return RidingChipFit.stack(RidingChipMeasure.widths(list, contents: contents, typeSize, samples: steady, cap: cap), room: room)
    }
}

struct RidingChip: View {
    let shown: RidingShown
    /// Its reading's content id: drive mode's chip is the scooter's red badge (Chip: accent fill, on-accent text, no name
    /// or icon), and the temperature and the clock name themselves (RidingLayout.chipNamesItself).
    var content: String? = nil
    let rung: Int
    /// The name step (Focus's rows take it from RidingChipRows); nil: the rung's own (RidingChipFit.nameStep).
    var step: Int? = nil
    var height: CGFloat = RidingChipMeasure.height
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap
    @Environment(\.ridingLearning) private var learningHook
    private var mode: Bool { content == RidingLayout.DRIVE_MODE }
    var body: some View {
        let nameFont = RidingChipMeasure.font(.medium, RidingChipMeasure.nameSize, typeSize, cap: labelCap)
        let valueSize = RidingType.size(RidingChipMeasure.valueSize, typeSize, cap: labelCap)
        HStack(spacing: RidingChipMeasure.iconGap) {
            switch RidingChipMeasure.mark(shown, content: content, rung: rung, step: step ?? RidingChipFit.nameStep(rung), nameFont: nameFont) {
            case .none: EmptyView()
            case .icon(let key):
                VoltLineIcon(key: key, size: RidingChipMeasure.icon).foregroundStyle(VoltPalette.muted)
            case .name(let name):
                Text(name).font(RidingType.font(.medium, RidingChipMeasure.nameSize, typeSize, cap: labelCap))
                    .foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
            }
            Text(shown.prefix + shown.main + shown.fraction + shown.suffix)
                .font(RidingType.font(.bold, RidingChipMeasure.valueSize, typeSize, cap: labelCap))
                .tracking(RidingChipMeasure.modeKern(mode, rung: rung, size: valueSize))
                .foregroundStyle(mode && shown.main != RidingShownFormat.noValue ? Color.white : RidingColors.tone(shown.tone)).lineLimit(1).fixedSize()
            // Range at this pace still learning: the "?" just after the dash, as wide as the name's text (council 2.0.8 P3).
            if shown.learning != .NONE, let hook = learningHook {
                RidingLearningCue(size: RidingType.size(RidingChipMeasure.nameSize, typeSize, cap: labelCap),
                                  ringing: RangeLearning.rings(shown.learning, seen: hook.seen, stopped: hook.stopped, motion: hook.motion,
                                                               onScreen: hook.onScreen))
            }
        }
        .padding(.leading, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.padding)
        .padding(.trailing, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.endPadding)
        .frame(height: height)
        .background(Capsule().fill(mode && shown.main != RidingShownFormat.noValue ? VoltPalette.accent : RidingColors.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spokenReading)
        .ridingLearningTap(shown, hook: learningHook)
    }
}

/// Android's riding icons by key (RidingLayout.icon): Volt's own line icons (Ui.drawSymbol through VoltLineIcon), one
/// drawing per key, so two readings never share one (average and max speed included).
enum RidingIcons {
    static func drawn(_ key: String) -> Bool { VoltLineIcon.drawn.contains(key) || VoltLineIcon.drawnForRiding.contains(key) }
}

/// Focus's chips in rows under the big number (RidingScreen.ChipsHead and ChipRows): split by RidingChipRows into as many
/// rows as half the head holds, every row at one rung, the chip that misses the last row hidden with every chip after it.
/// Split from every chip picked (a drive mode still waiting included) on its widest values alone (strictWidthAt), so the
/// rows and the number above them depend only on the room, the text size, the units and the chips picked, never on a
/// reading; a chip with nothing to show only hides, and the chips after it on its row close up.
enum RidingFocusChips {
    /// Android's CHIP_GAP_DP between chips and between rows, and ROWS_GAP_DP between the number and the rows.
    static let gap = 8, rowsGap: CGFloat = 4

    struct Placed: Equatable {
        var split: RidingChipRows
        var rowHeight: Int
        var widths: [Int]
        var showing: [Bool]
        var lefts: [Int]
        /// The rows' whole height (0: none), and the head's room left for the number.
        var height: CGFloat
        var numberHeight: CGFloat
    }

    static func place(contents: [String], readings: [String: RidingShown], samples: (String) -> [String], typeSize: DynamicTypeSize,
                      cap: CGFloat = RidingType.LABEL_CAP, width: CGFloat, height: CGFloat) -> Placed {
        let chips = contents.map { readings[$0] ?? RidingShown() }
        let marks: RidingChipFit.Marks = chips.indices.map { RidingChipMeasure.marks(chips[$0], content: contents[$0]) }
        let sampled = contents.map(samples)
        let strict: RidingChipFit.Widths = { chip, rung, step in
            var bare = chips[chip]
            // Its widest values alone where it has them; the value on show never moves a chip to another row.
            if !sampled[chip].isEmpty { bare.prefix = ""; bare.main = ""; bare.fraction = ""; bare.suffix = "" }
            return RidingChipMeasure.width(bare, content: contents[chip], rung: rung, step: step, typeSize, samples: sampled[chip], cap: cap)
        }
        let room = Int(width)
        let rowHeight = Int(RidingChipMeasure.height(typeSize, cap: cap))
        let most = Swift.max(0, RidingChipFit.stackable(chipHeight: rowHeight, gap: gap, height: Int(height / 2)))
        let split = RidingChipRows.split(marks, contents.map { Optional($0) }, full: strict, compact: strict, canStep: nil, gap: gap,
                                         room: room, most: most)
        var widths = [Int](repeating: 0, count: chips.count), showing = [Bool](repeating: false, count: chips.count)
        for i in chips.indices where split.row[i] >= 0 {
            let own = RidingChipMeasure.width(chips[i], content: contents[i], rung: split.rung, step: split.step[i], typeSize,
                                              samples: sampled[i], cap: cap)
            widths[i] = Swift.min(room, own)
            showing[i] = readings[contents[i]] != nil
        }
        showing = split.fitting(widths, showing, gap: gap, room: room)
        let rows = CGFloat(split.height(rowHeight: rowHeight, gap: gap))
        let taken = rows == 0 ? 0 : rows + rowsGap
        return Placed(split: split, rowHeight: rowHeight, widths: widths, showing: showing, lefts: split.lefts(widths, showing, gap: gap),
                      height: rows, numberHeight: Swift.max(0, height - taken))
    }
}

/// The Duo's inner display, or any window 600 pt or more on its smallest side (RidingChipPlace.wide): Focus's chips may sit
/// on the big number's unit line, right of the unit, when every chip picked fits one row there (RidingUnitLine.place).
enum RidingFocusUnitLine {
    /// Android's UNIT_LINE_GAP_DP (after the unit) and UNIT_LINE_CLEAR_DP (under the number's capitals); the number's own
    /// 2 pt above and 4 pt below (NumberView).
    static let gap = 16, clear = 6, topPx = 2, bottomPx = 4

    struct Metrics: Equatable { var cap, unitCap, unit, everyday: Float; var any: Bool }

    /// NumberView.unitLine: per point of the number's size, from its widest values (every figure an 8).
    static func metrics(_ samples: [RidingShown]) -> Metrics {
        let f = RidingNumberView.fonts(100, unitBelow: true)
        var unit: CGFloat = 0, everyday: CGFloat = 0, any = false
        for s in samples {
            let suffix = RidingNumberView.width(s.suffix, f.small)
            any = any || !s.suffix.isEmpty
            unit = max(unit, suffix)
            let main = RidingUnitLine.everyday(RidingChipMeasure.widest(s.main)) ?? ""
            let line = RidingNumberView.width(s.prefix, f.small) + RidingNumberView.width(main, f.big) + RidingNumberView.width(s.fraction, f.fraction)
            everyday = max(everyday, max(suffix, line))
        }
        return Metrics(cap: Float(RidingNumberView.cap(f.big) / 100), unitCap: Float(RidingNumberView.cap(f.small) / 100),
                       unit: Float(unit / 100), everyday: Float(everyday / 100), any: any)
    }

    /// The big number's widest values (RidingScreen.widest: its samples without chip, the dash left out), split as
    /// RidingShownFormat.shown splits the value on show. The unit line is chosen and placed from what the reading can show,
    /// never from the value on show, so the chips don't move when a reading first gets its unit or turns into a word
    /// (#1046 r1 F01). Readings shown only in words (the clock, ride and recording time, drive mode) and GPS accuracy (no
    /// fix on the iPhone yet: always the dash) have none, so no unit line.
    static func samples(_ content: String?, units: String, tenths: Bool, temperatureUnit: String?) -> [RidingShown] {
        let f = RidingShownFormat.self
        let distance = f.distanceUnit(units), speed = f.speedUnit(units)
        func sample(_ number: String, _ unit: String, approx: Bool = false) -> RidingShown {
            let figure = approx ? TextCatalog.string("riding_approx", number) : number
            return split(f.quantity(figure, unit), number: number)
        }
        switch content {
        case RidingLayout.SPEED?:
            var s = RidingShown()
            s.main = "888"
            s.fraction = tenths ? ".8" : ""
            s.suffix = speed
            return [s]
        case RidingLayout.RANGE_AT_PACE?, RidingLayout.RANGE_SCOOTER?, RidingLayout.RANGE_VOLT?:
            // Only what this content can show (RidingFocus.kinds); "Almost empty" is a word the highlight leaves out.
            let kinds = RidingFocus.kinds(content)
            var out: [RidingShown] = []
            if kinds.contains(.SCOOTER) { out.append(sample("888", distance)) }
            if kinds.contains(.VOLT) { out.append(sample("888", distance, approx: true)) }
            if kinds.contains(.AT_PACE) {
                out.append(sample("888", distance, approx: true))
                out.append(sample(f.decimal(88.8, 1), distance, approx: true))
            }
            return out
        case RidingLayout.BATTERY?:
            return [split(TextCatalog.string("fmt_percent", "888"), number: "888")]
        case RidingLayout.TRIP?:
            return [sample(f.decimal(888.8, 1), distance)]
        case RidingLayout.AVERAGE_SPEED?, RidingLayout.MAX_SPEED?:
            return [sample(f.decimal(RidingHighlightSize.SPEED_SAMPLE, 1), speed)]
        case RidingLayout.EFFICIENCY?:
            return [sample("-888", TextCatalog.string("riding_unit_wh_per", distance))]
        case RidingLayout.RIDE_ENERGY?:
            return [sample("8888", "Wh")]
        case RidingLayout.POWER?:
            return [sample("-8888", "W")]
        case RidingLayout.VOLTAGE?:
            return [sample(f.decimal(88.8, 1), "V")]
        case RidingLayout.CURRENT?:
            return [sample(f.decimal(-88.8, 1), "A")]
        case RidingLayout.ODOMETER?:
            return [sample(f.decimal(88888.8, 1), distance)]
        case RidingLayout.BATTERY_TEMPERATURE?:
            let unit = temperatureUnit == "f" ? "f" : "c"
            return [-88.0, 88.0].compactMap { (celsius: Double) -> RidingShown? in
                let value = DisplayTemperature.fromCelsius(celsius, unit)
                return value.isFinite ? sample(f.decimal(value, 0), DisplayTemperature.symbol(unit)) : nil
            }
        default:
            return []
        }
    }

    /// RidingShownFormat's split: the last number large, the text before and after it small.
    private static func split(_ text: String, number: String) -> RidingShown {
        var s = RidingShown()
        guard let range = text.range(of: number, options: .backwards) else { s.main = text; return s }
        s.prefix = String(text[..<range.lowerBound])
        s.main = number
        s.suffix = String(text[range.upperBound...])
        return s
    }

    /// The unit line's row in a number box (its top in the box, and the room right of the unit), or nil where there's none.
    static func place(_ m: Metrics, maxSize: CGFloat, box: CGSize, chipHeight: Int) -> RidingUnitLine.Place? {
        guard m.any else { return nil }
        let place = RidingUnitLine.place(capPerPx: m.cap, unitCapPerPx: m.unitCap, unitWidthPerPx: m.unit, everydayWidthPerPx: m.everyday,
                                         maxPx: Float(maxSize), width: Int(box.width), height: Int(box.height), topPx: topPx,
                                         bottomPx: bottomPx, chipHeight: chipHeight, gap: gap, clear: clear)
        return place.room > 0 ? place : nil
    }
}

/// Focus's head: the big number above its chips' rows, or on a wide window the chips on the number's unit line
/// (RidingScreen.ChipsHead), the choice held for the size and units until the layout changes (the model's
/// RidingChipPlace.Latch).
struct RidingFocusHead<Number: View>: View {
    @ObservedObject var model: RidingModel
    /// The big number's content, largest size and unit under it: the unit line is worked out from them.
    var big: String? = nil
    var maxSize: CGFloat = 200
    var unitBelow = true
    /// What RidingCell puts above and below the number: its label, and the Last line's room.
    var belowRoom = false
    /// The big number's gauge under it (a moved battery's strip), as its RidingCell is given it: nil for none.
    var gauge: RidingFocus.Gauge? = nil
    @ViewBuilder let number: () -> Number
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap
    @Environment(\.ridingWindow) private var window

    private var contents: [String] {
        RidingFrames.FOCUS_CHIPS.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }
    }

    /// The number's box in the head: under the cell's label (and its 2 pt), over the Last line's room, and over a moved
    /// battery's strip while it fits (RidingGaugedNumber): ChipsHead.unitLinePlace measures the number view alone, the
    /// Cell's gauge under it, so unit-line chips never run over the strip (#1056 r1 F01).
    private func box(_ size: CGSize) -> (top: CGFloat, size: CGSize) {
        let line = RidingType.uiFont(.regular, RidingMetrics.labelSize, typeSize, cap: labelCap).lineHeight
        let top = ceil(line) + 2
        let below = belowRoom ? ceil(line) + 2 : 0
        return (top, RidingFocusHead.numberBox(CGSize(width: size.width, height: max(0, size.height - top - below)), gauge: gauge,
                                               maxSize: maxSize, unitBelow: unitBelow))
    }

    /// The number's own box in the cell's number box: less a gauge under it while the gauge fits there.
    static func numberBox(_ box: CGSize, gauge: RidingFocus.Gauge?, maxSize: CGFloat, unitBelow: Bool) -> CGSize {
        guard let gauge, gauge != .BESIDE, RidingGaugedNumber.fits(gauge, maxSize: maxSize, unitBelow: unitBelow, box: box) else { return box }
        return CGSize(width: box.width, height: Swift.max(0, box.height - CGFloat(RidingFocus.belowDp(gauge))))
    }

    /// The chips' place on the unit line (their row's top in the head and the room), or nil for rows under the number.
    private func onLine(_ picked: [String], _ size: CGSize) -> (top: CGFloat, placed: RidingFocusChips.Placed)? {
        guard RidingChipPlace.wide(Int(min(window.width, window.height))), unitBelow, let big, !picked.isEmpty else { return nil }
        let rowHeight = Int(RidingChipMeasure.height(typeSize, cap: labelCap))
        let numberBox = box(size)
        // From the reading's widest values, never the value on show (#1046 r1 F01).
        let metrics = RidingFocusUnitLine.metrics(model.unitLineSamples(big))
        guard let place = RidingFocusUnitLine.place(metrics, maxSize: maxSize, box: numberBox.size, chipHeight: rowHeight) else { return nil }
        let oneRow = RidingFocusChips.place(contents: picked, readings: model.snapshot.readings, samples: model.chipSamples, typeSize: typeSize,
                                            cap: labelCap, width: CGFloat(place.room), height: CGFloat(rowHeight * 2))
        // Held per size and the rider's units (Android's units()), until the tune menu changes the layout (#1046 r1 F02).
        let chosen = model.unitLineLatch.choose(width: Int(size.width), height: Int(size.height), units: model.riderUnits) {
            RidingChipPlace.onUnitLine(wide: true, unitBelow: true, hasUnit: true, room: place.room, oneRow: oneRow.split)
        }
        return chosen ? (numberBox.top + CGFloat(place.top), oneRow) : nil
    }

    var body: some View {
        GeometryReader { g in
            let picked = contents
            if let line = onLine(picked, g.size) {
                let across = CGFloat(line.placed.split.across(line.placed.widths, line.placed.showing, gap: RidingFocusChips.gap))
                ZStack(alignment: .topLeading) {
                    number().frame(width: g.size.width, height: g.size.height)
                    chips(picked, line.placed).frame(width: across, height: line.placed.height, alignment: .topLeading)
                        .offset(x: g.size.width - across, y: line.top)
                }
            } else {
                let placed = RidingFocusChips.place(contents: picked, readings: model.snapshot.readings, samples: model.chipSamples,
                                                    typeSize: typeSize, cap: labelCap, width: g.size.width, height: g.size.height)
                VStack(spacing: 0) {
                    number().frame(height: placed.numberHeight)
                    if placed.height > 0 {
                        chips(picked, placed)
                            .frame(width: g.size.width, height: placed.height, alignment: .topLeading)
                            .padding(.top, RidingFocusChips.rowsGap)
                    }
                }
            }
        }
    }

    private func chips(_ picked: [String], _ placed: RidingFocusChips.Placed) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(picked.enumerated()), id: \.offset) { i, content in
                if placed.showing[i], let chip = model.snapshot.readings[content] {
                    RidingChip(shown: chip, content: content, rung: placed.split.rung, step: placed.split.step[i], height: CGFloat(placed.rowHeight))
                        .frame(width: CGFloat(placed.widths[i]), alignment: .leading)
                        .offset(x: CGFloat(placed.lefts[i]), y: CGFloat(placed.split.row[i] * (placed.rowHeight + RidingFocusChips.gap)))
                }
            }
        }
    }
}

private struct RidingWindowKey: EnvironmentKey {
    static let defaultValue = CGSize.zero
}

extension EnvironmentValues {
    /// The window riding mode fills (RidingWindow.size), for the parts that read its shape (Focus's unit line).
    var ridingWindow: CGSize {
        get { self[RidingWindowKey.self] }
        set { self[RidingWindowKey.self] = newValue }
    }
}
