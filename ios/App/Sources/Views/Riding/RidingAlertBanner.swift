// Riding mode's battery alert banner (RidingAlertBanner.java): an alert that fires while riding mode is open shows here
// instead of a dialog over the speed, so the speed, the power bar, Lock and Record stay in view and keep working. A
// battery icon, the alert's title on the narrow-label ladder (full, short, then the icon alone), and Stop sound (Stop)
// while the alarm sounds, otherwise a close button. What shows and for how long is the hub's RidingAlert: a silent alert
// hides after ten seconds in view, a sounding one when the sound ends; a silent one waits, its time stopped, only while
// Volt's own sheet covers riding mode. Over the top bar between back and the end when the scooter is connected and that
// room holds it; otherwise on its own row under the top bar (and whenever the scooter's warning chip shows, so the chip
// keeps its own taps). VoiceOver reads the alert as it appears.

import SwiftUI
import UIKit
import VoltKit

extension RidingAlert {
    /// The title's rungs, longest first (RidingAlert.titles).
    var titles: [String] {
        let level = RidingShownFormat.integer(Double(self.level))
        switch event {
        case .low: return [TextCatalog.string("riding_alert_low", level), TextCatalog.string("riding_alert_low_short", level)]
        case .charge: return [TextCatalog.string("riding_alert_charged", level), TextCatalog.string("riding_alert_charged_short")]
        case .full: return [TextCatalog.string("riding_alert_full"), TextCatalog.string("riding_alert_full_short")]
        // Paused and time-limit alerts never fire in sight; their notice title stands in should one ever arrive.
        default: return [ChargeAlertPolicy.alertTitle(event, self.level)]
        }
    }

    /// What VoiceOver reads when the banner appears: the full title and the alert's sentence.
    var spoken: String { TextCatalog.string("riding_alert_spoken", titles[0], text) }

    /// The button's rungs while the alarm sounds, longest first.
    static var stopLabels: [String] { [TextCatalog.string("riding_alert_stop"), TextCatalog.string("riding_alert_stop_short")] }
}

/// What the banner draws (in the riding snapshot).
struct RidingAlertLook: Equatable {
    let id: Int64
    let titles: [String]
    let spoken: String
    let sounding: Bool
}

enum RidingAlertMetrics {
    static let height: CGFloat = 56, icon: CGFloat = 24, gap: CGFloat = 10, titleEnd: CGFloat = 8, start: CGFloat = 16
    static let backGap: CGFloat = 12, rowGap: CGFloat = 10
    static let stopPad: CGFloat = 22, stopInset: CGFloat = 6

    /// The least room it takes over the top bar: padding, icon, short title and the shortest button (RidingAlertBanner.needed).
    static func needed(_ look: RidingAlertLook, font: UIFont) -> CGFloat {
        let shortTitle = (look.titles.last ?? "") as NSString
        let title = ceil(shortTitle.size(withAttributes: [.font: font]).width)
        var button = height
        if look.sounding, let stop = RidingAlert.stopLabels.last {
            button = max(button, ceil((stop as NSString).size(withAttributes: [.font: font]).width) + stopPad * 2 + stopInset)
        }
        return start + icon + gap + titleEnd + title + button
    }
}

struct RidingAlertBannerView: View {
    let look: RidingAlertLook
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            // Android's line battery (ui.icon("battery"), on-accent).
            VoltLineIcon(key: "battery", size: RidingAlertMetrics.icon).foregroundStyle(.white)
                .accessibilityHidden(true)
            // The empty last rung leaves the icon alone when no title fits.
            RidingLadder(rungs: look.titles + [""], size: RidingMetrics.labelSize, weight: .semibold, color: .white, autoSize: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, RidingAlertMetrics.gap)
                .padding(.trailing, RidingAlertMetrics.titleEnd)
                .accessibilityHidden(true)
            if look.sounding {
                Button(action: close) {
                    RidingLadder(rungs: RidingAlert.stopLabels, size: RidingMetrics.labelSize, weight: .semibold, color: VoltPalette.accent)
                        .padding(.horizontal, RidingAlertMetrics.stopPad)
                        .frame(minWidth: RidingAlertMetrics.height, minHeight: 44)
                        .background(Capsule().fill(Color.white))
                        .padding(.trailing, RidingAlertMetrics.stopInset)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.voltPill)
                .accessibilityLabel(RidingAlert.stopLabels[0])
                .accessibilityIdentifier("riding_alert_stop")
            } else {
                Button(action: close) {
                    VoltLineIcon(key: "close", size: 22).foregroundStyle(.white)
                        .frame(width: RidingAlertMetrics.height, height: RidingAlertMetrics.height)
                        .contentShape(Rectangle())
                }
                // On the banner's accent capsule: the disc's white at 45/255 (a row tint wouldn't show on the accent).
                .buttonStyle(.voltDisc(onAccent: true))
                .accessibilityLabel(TextCatalog.string("riding_alert_close"))
                .accessibilityIdentifier("riding_alert_close")
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, RidingAlertMetrics.start)
        .frame(height: RidingAlertMetrics.height)
        .background(Capsule().fill(VoltPalette.accent))
        .contentShape(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(look.spoken)
        .accessibilityIdentifier("riding_alert_banner")
        .onAppear { UIAccessibility.post(notification: .announcement, argument: look.spoken) }
        .onChange(of: look.id) { _, _ in UIAccessibility.post(notification: .announcement, argument: look.spoken) }
    }
}
