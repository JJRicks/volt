// Night vision over the whole riding view: NightVision.MATRIX through a colorEffect shader (NightVision.metal), every
// pixel, the matrix given from VoltKit so the screen and the rule can't drift apart (RidingNightPixelTests checks a set of
// colours against NightVision.filter).

import SwiftUI
import VoltKit

extension View {
    /// The riding view through night vision's matrix while `on` (amount 1), untouched otherwise. The effect stays in the
    /// view tree either way (isEnabled), so turning night vision on or off never rebuilds the riding view. SwiftUI still
    /// flattens the view for it while it's off, so a UIKit-backed view inside (a ProgressView, a Toggle) draws as its
    /// yellow placeholder whether night vision shows or not: none may be used under it (RidingNightPixelTests'
    /// testNothingUnderTheEffectIsDrawnByUIKit, R1b's sweep).
    func nightVision(_ on: Bool) -> some View { nightVision(amount: on ? 1 : 0) }

    /// Part way through the fade (RidingNight.look): NightFade.matrix for the amount, 0 normal, 1 night vision.
    func nightVision(amount: Float) -> some View {
        colorEffect(ShaderLibrary.nightVision(.floatArray(NightFade.matrix(amount))), isEnabled: NightFade.clamp(amount) > 0)
    }
}
