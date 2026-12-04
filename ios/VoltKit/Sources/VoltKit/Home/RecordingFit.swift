// RecordingFit.java's sharing of Home's recording moment's height (split, and the end of layout that spreads the room
// left over between the moment's gaps), so the moment fills the top area without a blank band under it. The rest of
// RecordingFit (the time's size, the ribbon's drawing, the head ladder) comes with the moment's ribbon and button.

import Foundation

public enum RecordingFit {
    /// The mock-up's gap between the parts and its room under the button (dp).
    public static let GAP_DP = 10, BOTTOM_DP = 12
    /// The ribbon's least, usual and largest heights (dp).
    public static let RIBBON_DP = 92, MIN_RIBBON_DP = 56, MAX_RIBBON_DP = 132

    /// RecordingFit.split: how the height left once the head row, the readings, the button and their gaps have theirs is
    /// shared between the time's box, the ribbon and the room under the button. Returns [time box, ribbon, ribbon gap,
    /// under the button].
    public static func split(_ room: Int, clockFull: Int, clockFloor: Int, ribbonFull: Int, ribbonMin: Int, ribbonMax: Int,
                             gap: Int, bottom: Int) -> [Int] {
        let left = max(0, room)
        let besideRibbon = clockFull + gap
        if left - besideRibbon - bottom >= ribbonFull {
            let ribbon = min(max(ribbonFull, ribbonMax), left - besideRibbon - bottom)
            return [clockFull, ribbon, gap, left - besideRibbon - ribbon]
        }
        if left - besideRibbon >= ribbonFull { return [clockFull, ribbonFull, gap, left - besideRibbon - ribbonFull] }
        if left - besideRibbon >= ribbonMin { return [clockFull, left - besideRibbon, gap, 0] }
        let box = min(clockFull, max(min(clockFull, clockFloor), left))
        return [box, 0, 0, max(0, left - box)]
    }

    /// The end of RecordingFit.layout: the room under the last part (`bottom`) is shared between that room and the
    /// `gaps` gaps between the parts, so no stretch of it reads as a band. With a ribbon only what passes the mock-up's
    /// 12 dp is shared. Returns what each gap takes over its own size, and what stays under the last part.
    public static func spread(bottom: Int, ribbon: Int, gaps: Int) -> (spread: Int, bottom: Int) {
        let extra = ribbon > 0 ? max(0, bottom - BOTTOM_DP) : max(0, bottom)
        let each = extra / (max(0, gaps) + 1)
        return (each, bottom - max(0, gaps) * each)
    }
}
