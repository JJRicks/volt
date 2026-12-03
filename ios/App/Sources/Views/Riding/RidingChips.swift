// The chips (RidingScreen's ChipRow and ChipColumn): measured once on each chip's widest value (its figures as 8s, the
// font's widest), fitted by RidingChipFit with one rung for the whole row and hidden only from the end, and the fit
// latched for the width, text size and layout until riding mode is left or the layout edited, so nothing reshuffles
// while riding (RidingModel.chipFit).

import SwiftUI
import UIKit
import VoltKit

enum RidingChipMeasure {
    static let gap = 8
    static let valueSize: CGFloat = 22
    static let nameSize: CGFloat = 13
    static let padding: CGFloat = 14
    static let tightPadding: CGFloat = 7
    static let icon: CGFloat = 18

    static func font(_ weight: Saira.Weight, _ size: CGFloat) -> UIFont {
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        return UIFont(name: weight.rawValue, size: scaled) ?? .systemFont(ofSize: scaled)
    }

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The widest a value can draw: every figure as 8.
    static func widest(_ text: String) -> String {
        String(text.map { $0.isNumber ? "8" : $0 })
    }

    /// One chip's widths at each rung (RidingChipFit's rows: rung by chip).
    static func widths(_ chips: [RidingShown]) -> [[Int]] {
        let valueFont = font(.bold, valueSize), nameFont = font(.medium, nameSize)
        return (0..<RidingChipFit.RUNGS).map { rung in
            chips.map { c in
                let value = width(widest(c.prefix + c.main + c.fraction + c.suffix), valueFont)
                let step = RidingChipFit.nameStep(rung)
                let names = c.rungs
                var name: CGFloat = 0
                if step == RidingChipFit.NAME_ICON, c.icon != nil { name = icon }
                else if !names.isEmpty { name = width(names[min(step, names.count - 1)], nameFont) }
                let pad = rung == RidingChipFit.TIGHT ? tightPadding : padding
                let deco: CGFloat = rung < RidingChipFit.NO_ICONS && c.icon != nil && step != RidingChipFit.NAME_ICON ? icon + 4 : 0
                return Int(ceil(pad * 2 + deco + name + 6 + value))
            }
        }
    }
}

struct RidingChipRow: View {
    @ObservedObject var model: RidingModel
    let spots: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var chips: [RidingShown] {
        spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.compactMap { model.snapshot.readings[$0] }
    }

    var body: some View {
        let list = chips
        if list.isEmpty { EmptyView() } else {
            GeometryReader { g in
                let fit = model.chipFit(key: "row|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)") {
                    RidingChipFit.choose(RidingChipMeasure.widths(list), gap: RidingChipMeasure.gap, room: Int(g.size.width))
                }
                HStack(spacing: CGFloat(RidingChipMeasure.gap)) {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                        if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, rung: fit.rung) }
                    }
                }
            }
            .frame(height: 52)
        }
    }
}

struct RidingChipColumn: View {
    @ObservedObject var model: RidingModel
    let spots: [String]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let list = spots.compactMap { model.snapshot.spots[$0] }.filter { RidingLayout.shows($0) }.compactMap { model.snapshot.readings[$0] }
        GeometryReader { g in
            let fit = model.chipFit(key: "column|\(spots.joined(separator: ","))|\(Int(g.size.width))|\(typeSize)") {
                RidingChipFit.stack(RidingChipMeasure.widths(list), room: Int(g.size.width))
            }
            VStack(alignment: .trailing, spacing: CGFloat(RidingChipMeasure.gap)) {
                ForEach(Array(list.enumerated()), id: \.offset) { i, chip in
                    if i < fit.shown.count, fit.shown[i] { RidingChip(shown: chip, rung: fit.rung) }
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
    var body: some View {
        let step = RidingChipFit.nameStep(rung)
        let pad = rung == RidingChipFit.TIGHT ? RidingChipMeasure.tightPadding : RidingChipMeasure.padding
        HStack(spacing: 6) {
            if step == RidingChipFit.NAME_ICON, let icon = shown.icon {
                Image(systemName: RidingIcons.symbol(icon)).font(.system(size: 15)).foregroundStyle(VoltPalette.muted)
            } else if !shown.rungs.isEmpty {
                Text(shown.rungs[min(step, shown.rungs.count - 1)]).font(Saira.font(.medium, RidingChipMeasure.nameSize, relativeTo: .body))
                    .foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
            }
            Text(shown.prefix + shown.main + shown.fraction + shown.suffix)
                .font(Saira.font(.bold, RidingChipMeasure.valueSize, relativeTo: .body))
                .foregroundStyle(RidingColors.tone(shown.tone)).lineLimit(1).fixedSize().monospacedDigit()
        }
        .padding(.horizontal, pad)
        .frame(height: 48)
        .background(Capsule().fill(VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spokenReading)
    }
}

/// Android's riding icons by key, as SF Symbols.
enum RidingIcons {
    static func symbol(_ key: String) -> String {
        switch key {
        case "speed": return "speedometer"
        case "route": return "point.topleft.down.to.point.bottomright.curvepath"
        case "battery": return "battery.75percent"
        case "temperature": return "thermometer.medium"
        case "clock": return "clock"
        case "power": return "bolt"
        default: return "circle"
        }
    }
}
