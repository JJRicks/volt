// The Restore screen's bar while a wait runs (BackupActivity.follow, 2.0.9): in the spinner's place, a bar from empty to
// full, the step's words under it and, on the line below, how far that step has got ("42 of 156", "240 MB of 651 MB").
// Both lines are paragraph size and wrap by words; each keeps its line while empty, so nothing jumps when words come.
// A step with nothing to measure moves the bar on its own; with Reduce Motion that is a slow fade instead of a slide.
import SwiftUI
import VoltKit

struct RestoreBarView: View {
    let bar: RestoreBar
    /// What the bar is a wait for (the status line above it): VoiceOver reads it with the bar's percentage.
    let status: String
    let size: (Int64) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RestoreBarTrack(fraction: bar.fraction, moving: bar.moving)
                .padding(.top, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(status)
                .accessibilityValue(bar.moving ? "" : Self.percent(bar.fraction))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("restore-progress-bar")
            line(bar.words.flatMap(RestoreBar.words), color: VoltPalette.text, id: "restore-progress-step")
                .padding(.top, 8)
            line(bar.count.map { RestoreBar.count($0, locale: AppSettingsState.displayLocale, size: size) }, color: VoltPalette.muted, id: "restore-progress-count")
                .padding(.top, 2)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ text: String?, color: Color, id: String) -> some View {
        Text(text ?? " ")
            .font(VoltType.backupParagraph.font)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(text == nil ? 0 : 1)
            .accessibilityHidden(text == nil)
            .accessibilityIdentifier(id)
    }

    /// The bar's value as VoiceOver reads it: a whole percent in the shown language.
    static func percent(_ fraction: Double) -> String {
        let number = NumberFormatter()
        number.locale = AppSettingsState.displayLocale
        number.numberStyle = .percent
        number.maximumFractionDigits = 0
        return number.string(from: NSNumber(value: fraction)) ?? "\(Int(fraction * 100))%"
    }
}

/// The bar itself: Android's horizontal ProgressBar, 4 pt, accent over the outline colour.
struct RestoreBarTrack: View {
    let fraction: Double
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.outline)
                if moving { movingFill(geometry.size.width) } else {
                    Capsule().fill(VoltPalette.accent)
                        .frame(width: geometry.size.width * min(1, max(0, fraction)))
                        .voltAnimation(.easeOut(duration: 0.25), value: fraction)
                }
            }
        }
        .frame(height: 4)
        .clipShape(Capsule())
    }

    /// Nothing to measure: a stretch of the bar slides across (a fade in place with Reduce Motion).
    @ViewBuilder private func movingFill(_ width: CGFloat) -> some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            if reduceMotion {
                Capsule().fill(VoltPalette.accent).opacity(0.35 + 0.35 * (1 + sin(t * 2.4)) / 2)
            } else {
                let phase = t.truncatingRemainder(dividingBy: 1.6) / 1.6
                Capsule().fill(VoltPalette.accent)
                    .frame(width: width * 0.35)
                    .offset(x: -width * 0.35 + (width * 1.35) * phase)
            }
        }
    }
}
