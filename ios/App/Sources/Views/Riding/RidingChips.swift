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

    static func font(_ weight: Saira.Weight, _ size: CGFloat, _ typeSize: DynamicTypeSize) -> UIFont {
        RidingType.uiFont(weight, size, typeSize)
    }

    /// The room the "?" takes after a chip's value: a gap and the circle, sized from the chip's name (Chip.cueRoom).
    static func cueRoom(_ typeSize: DynamicTypeSize) -> CGFloat { RidingType.size(nameSize, typeSize) + iconGap }

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// A chip carrying the "?" measures again when it shows or goes (Chip.learning resets its widths).
    static func learningKey(_ chips: [RidingShown]) -> String { chips.contains { $0.learning != .NONE } ? "|learning" : "" }

    /// The widest a value can draw: every figure as 8.
    static func widest(_ text: String) -> String {
        String(text.map { $0.isNumber ? "8" : $0 })
    }

    /// One chip's widths at each rung (RidingChipFit's rows: rung by chip).
    /// `samples`: each chip's widest values (RidingChipSamples), measured with the value on show; the widest one counts.
    static func widths(_ chips: [RidingShown], _ typeSize: DynamicTypeSize, samples: [[String]] = []) -> [[Int]] {
        let valueFont = font(.bold, valueSize, typeSize), nameFont = font(.medium, nameSize, typeSize)
        return (0..<RidingChipFit.RUNGS).map { rung in
            chips.enumerated().map { i, c in
                let shown = [c.prefix + c.main + c.fraction + c.suffix] + (i < samples.count ? samples[i] : [])
                var value = shown.map { width(widest($0), valueFont) }.max() ?? 0
                // Still learning: the dash and its "?" must fit too (a chip sized from its widest values almost always
                // has it; Chip.measureWidth, council 2.0.8 P3).
                if c.learning != .NONE { value = max(value, width(RidingShownFormat.noValue, valueFont) + cueRoom(typeSize)) }
                let step = RidingChipFit.nameStep(rung)
                let names = c.rungs
                var name: CGFloat = 0
                if step == RidingChipFit.NAME_ICON, c.icon != nil { name = icon }
                else if !names.isEmpty { name = width(names[min(step, names.count - 1)], nameFont) }
                                let deco: CGFloat = rung < RidingChipFit.NO_ICONS && c.icon != nil && step != RidingChipFit.NAME_ICON ? icon + iconGap : 0
                let ends = rung == RidingChipFit.TIGHT ? tightPadding * 2 : padding + endPadding
                return Int(ceil(ends + deco + name + iconGap + value))
            }
        }
    }
}

struct RidingChipRow: View {
    @ObservedObject var model: RidingModel
    let spots: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var contents: [String] {
        spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.filter { model.snapshot.readings[$0] != nil }
    }

    var body: some View {
        let shownContents = contents
        let list = shownContents.compactMap { model.snapshot.readings[$0] }
        if list.isEmpty { EmptyView() } else {
            GeometryReader { g in
                let fit = model.chipFit(key: "row|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)\(RidingChipMeasure.learningKey(list))") {
                    RidingChipFit.choose(RidingChipMeasure.widths(list, typeSize, samples: shownContents.map(model.chipSamples)),
                                         gap: RidingChipMeasure.gap, room: Int(g.size.width))
                }
                HStack(spacing: CGFloat(RidingChipMeasure.gap)) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                        if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, rung: fit.rung, mode: shownContents[i] == RidingLayout.DRIVE_MODE) }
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

    var body: some View {
        let shownContents = spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.filter { model.snapshot.readings[$0] != nil }
        let list = shownContents.compactMap { model.snapshot.readings[$0] }
        GeometryReader { g in
            let room = Int(g.size.width)
            let samples = shownContents.map(model.chipSamples)
            let follows = Self.follows(list, typeSize, samples: samples, room: room)
            let fit = model.chipFit(key: "column|\(spots.joined(separator: ","))|\(room)|\(typeSize)\(RidingChipMeasure.learningKey(list))\(Self.followKey(list, follows))") {
                Self.fit(list, typeSize, samples: samples, follows: follows, room: room)
            }
            VStack(alignment: .trailing, spacing: CGFloat(RidingChipMeasure.gap)) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                    if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, rung: fit.rung, mode: shownContents[i] == RidingLayout.DRIVE_MODE) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: 220)
    }

    /// The chips whose widest value can't fit the column even alone at the tightest rung (Range at this pace's "Almost
    /// empty" beside the speed): each follows the value on show, as every chip once did, instead of never showing; the
    /// others stay sized from their widest values (RidingScreen.fitColumn, Android a0acc718).
    static func follows(_ list: [RidingShown], _ typeSize: DynamicTypeSize, samples: [[String]], room: Int) -> [Bool] {
        let tight = RidingChipMeasure.widths(list, typeSize, samples: samples)[RidingChipFit.TIGHT]
        return tight.map { $0 > room }
    }

    /// A following chip's value in the latch key: it's fitted again when its value changes (Android measures it each time).
    static func followKey(_ list: [RidingShown], _ follows: [Bool]) -> String {
        let values = list.indices.filter { follows[$0] }.map { "\($0)=" + list[$0].prefix + list[$0].main + list[$0].fraction + list[$0].suffix }
        return values.isEmpty ? "" : "|follows:" + values.joined(separator: "\u{1}")
    }

    /// The column's fit: a following chip measured on the value it shows, the rest on their widest values.
    static func fit(_ list: [RidingShown], _ typeSize: DynamicTypeSize, samples: [[String]], follows: [Bool], room: Int) -> RidingChipFit {
        let steady = list.indices.map { i in i < follows.count && follows[i] ? [] : i < samples.count ? samples[i] : [] }
        return RidingChipFit.stack(RidingChipMeasure.widths(list, typeSize, samples: steady), room: room)
    }
}

struct RidingChip: View {
    let shown: RidingShown
    let rung: Int
    /// Drive mode's chip is the scooter's red badge (Chip: accent fill, on-accent text, no name or icon).
    var mode = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLearning) private var learningHook
    var body: some View {
        let step = RidingChipFit.nameStep(rung)
        HStack(spacing: RidingChipMeasure.iconGap) {
            if mode {
                EmptyView()
            } else if step == RidingChipFit.NAME_ICON, let icon = shown.icon {
                Image(systemName: RidingIcons.symbol(icon)).font(.system(size: 15)).foregroundStyle(VoltPalette.muted)
            } else if !shown.rungs.isEmpty {
                Text(shown.rungs[min(step, shown.rungs.count - 1)]).font(RidingType.font(.medium, RidingChipMeasure.nameSize, typeSize))
                    .foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
            }
            Text(shown.prefix + shown.main + shown.fraction + shown.suffix)
                .font(RidingType.font(.bold, RidingChipMeasure.valueSize, typeSize))
                .foregroundStyle(mode && shown.main != RidingShownFormat.noValue ? Color.white : RidingColors.tone(shown.tone)).lineLimit(1).fixedSize()
            // Range at this pace still learning: the "?" just after the dash, as wide as the name's text (council 2.0.8 P3).
            if shown.learning != .NONE, let hook = learningHook {
                RidingLearningCue(size: RidingType.size(RidingChipMeasure.nameSize, typeSize),
                                  ringing: RangeLearning.rings(shown.learning, seen: hook.seen, stopped: hook.stopped, motion: hook.motion,
                                                               onScreen: hook.onScreen))
            }
        }
        .padding(.leading, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.padding)
        .padding(.trailing, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.endPadding)
        .frame(height: RidingChipMeasure.height)
        .background(Capsule().fill(mode && shown.main != RidingShownFormat.noValue ? VoltPalette.accent : VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spokenReading)
        .ridingLearningTap(shown, hook: learningHook)
    }
}

/// Android's riding icons by key (RidingLayout.icon), as SF Symbols: one symbol per key, so two readings never share one
/// (average and max speed included).
enum RidingIcons {
    static let symbols: [String: String] = [
        "speed": "speedometer",
        "speed_average": "gauge.with.dots.needle.33percent",
        "speed_max": "gauge.with.dots.needle.100percent",
        "route": "point.topleft.down.to.point.bottomright.curvepath",
        "trip": "flag.checkered",
        "distance": "road.lanes",
        "battery": "battery.75percent",
        "temperature": "thermometer.medium",
        "clock": "clock",
        "stopwatch": "stopwatch",
        "recording": "record.circle",
        "power": "bolt",
        "energy": "bolt.batteryblock",
        "efficiency": "leaf",
        "voltage": "v.circle",
        "current": "a.circle",
        "mode": "gauge.open.with.lines.needle.33percent.and.arrowtriangle",
        "gps_accuracy": "location.circle",
    ]
    static func symbol(_ key: String) -> String { symbols[key] ?? "circle" }
}
