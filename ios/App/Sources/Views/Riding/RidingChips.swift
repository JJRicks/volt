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

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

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
                let value = shown.map { width(widest($0), valueFont) }.max() ?? 0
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
                let fit = model.chipFit(key: "row|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)") {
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
            let fit = model.chipFit(key: "column|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)") {
                RidingChipFit.stack(RidingChipMeasure.widths(list, typeSize, samples: shownContents.map(model.chipSamples)), room: Int(g.size.width))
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
}

struct RidingChip: View {
    let shown: RidingShown
    let rung: Int
    /// Drive mode's chip is the scooter's red badge (Chip: accent fill, on-accent text, no name or icon).
    var mode = false
    @Environment(\.dynamicTypeSize) private var typeSize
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
        }
        .padding(.leading, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.padding)
        .padding(.trailing, rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.endPadding)
        .frame(height: RidingChipMeasure.height)
        .background(Capsule().fill(mode && shown.main != RidingShownFormat.noValue ? VoltPalette.accent : VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spokenReading)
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
