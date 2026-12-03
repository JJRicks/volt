// Riding mode (MainActivity.openRiding's full-screen layer): over every page, from the root, with its phone settings and
// its life with the scene (RidingModeHost). Its own views and model are in Views/Riding/.

import SwiftUI
import VoltKit

final class RidingArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in content.ridingMode() }
    }
}
