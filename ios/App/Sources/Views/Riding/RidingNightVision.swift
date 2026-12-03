// Night vision over the whole riding view: NightVision.MATRIX through a colorEffect shader (NightVision.metal), every
// pixel, the matrix given from VoltKit so the screen and the rule can't drift apart (RidingNightPixelTests checks a set of
// colours against NightVision.filter).

import SwiftUI
import VoltKit

extension View {
    /// The riding view through night vision's matrix while `on` (amount 1), untouched otherwise. The effect stays in the
    /// view tree either way (isEnabled), so turning night vision on or off never rebuilds the riding view.
    func nightVision(_ on: Bool) -> some View {
        colorEffect(ShaderLibrary.nightVision(.floatArray(NightFade.matrix(1))), isEnabled: on)
    }
}
