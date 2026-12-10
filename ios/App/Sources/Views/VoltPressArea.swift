// Android's press ripple for an area that opens something on a tap but isn't a Button (parity C06): Home's Just back and
// Recording moment cards (JustBackView.java:89, RecordingView.java:102: the accent at 26/255 in the card's 20 dp
// corners, no shrink). The card keeps its own tap (a SpatialTapGesture or onTapGesture); this adds the press look while
// the finger is down, and the look goes once the finger moves (a scroll) or lifts. Buttons inside the card (Just back's
// X and tiles) take their own touches first, so the card shows no press under them, as Android's own children.

import SwiftUI

enum VoltPressArea {
    /// How far the finger may move before the touch is a scroll and the press look goes (the system's touch slop).
    static let slop: CGFloat = 10
    /// Long enough never to end while a finger is down: the gesture only tracks the press.
    static let hold: Double = 3_600
}

extension View {
    /// The area's tap with Android's row press look over it: `tap` runs on a tap, and while a finger is down the
    /// accent at 26/255 fills `shape`. `tap` gets the tap's location in `space`.
    func voltPressArea(shape: VoltPressShape, in space: CoordinateSpace = .local, tap: @escaping (CGPoint) -> Void) -> some View {
        modifier(VoltPressAreaLook(shape: shape, space: space, tap: tap))
    }
}

private struct VoltPressAreaLook: ViewModifier {
    let shape: VoltPressShape
    let space: CoordinateSpace
    let tap: (CGPoint) -> Void
    @GestureState private var pressed = false

    func body(content: Content) -> some View {
        content
            .voltPress(pressed, tint: VoltPress.rowTint, shape: shape, scales: false)
            .gesture(
                SpatialTapGesture(coordinateSpace: space).onEnded { tap($0.location) }
                    .simultaneously(with: LongPressGesture(minimumDuration: VoltPressArea.hold, maximumDistance: VoltPressArea.slop)
                        .updating($pressed) { down, state, _ in state = down })
            )
    }
}
