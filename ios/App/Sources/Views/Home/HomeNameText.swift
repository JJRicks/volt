// Home's scooter name in its header (DashboardScreen.nameLine: 23 pt bold, at most two lines, the end cut with "…", never
// made smaller on Widgets Home). The lines are HomeNameLines' for the measured room, each drawn as its own line, so the
// name breaks only where the system's line breaking allows (spaces, after hyphens, between CJK characters) and a word
// too long for its line ends in "…" instead of breaking (the owner's ladder rule).
// Clean Home's header passes CleanHeaderFit's lines and size.

import SwiftUI
import UIKit
import VoltKit

struct HomeNameText: View {
    let title: String
    /// The room for the name's lines (pt); 0 before it's measured, when the name shows on one line.
    let room: CGFloat
    var maxLines: Int = HomeNameLines.maxLines
    /// Clean Home's smaller size (CleanHeaderFit.Name.scale); Widgets Home's name is never smaller.
    var scale: Float = 1
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let full = VoltType.homeName
        let spec = VoltTypeSpec(full.weight, full.size * CGFloat(scale), full.style)
        let lines: [String] = HomeNameText.lines(title, room: room, maxLines: maxLines, scale: scale, font: full.uiFont(typeSize))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                // One line each: should the drawn width differ from the measured one, the line ends in "…", never wraps.
                Text(verbatim: line).font(spec.font).lineLimit(1).truncationMode(.tail)
            }
        }
        .foregroundStyle(VoltPalette.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HomeNameLines.shown(title))
        .accessibilityAddTraits(.isHeader)
    }

    /// The name's lines in `room` (pt), widths measured in `font` (the full size) against the room at full size, as
    /// CleanHeaderFit measures.
    static func lines(_ title: String, room: CGFloat, maxLines: Int = HomeNameLines.maxLines, scale: Float = 1,
                      font: UIFont) -> [String] {
        guard room > 0 else { return [HomeNameLines.shown(title)] }
        let fullRoom: Float = Float(room) / (scale > 0 ? scale : 1)
        return HomeNameLines.lines(title, room: fullRoom, maxLines: maxLines) { text in
            Float(ceil((text as NSString).size(withAttributes: [.font: font]).width))
        }
    }
}
