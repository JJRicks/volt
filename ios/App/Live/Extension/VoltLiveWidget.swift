// The VoltLive widget extension: Volt's Live Activity (Android's ongoing notice 71) on the lock screen and in the
// Dynamic Island. It only draws what the app put in the activity's state (Live/Shared).

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VoltLiveBundle: WidgetBundle {
    var body: some Widget {
        VoltLiveWidget()
        // The home-screen widgets (VoltHomeWidgets.swift): the active scooter's last known battery, charging and lock.
        VoltBatteryWidget()
        VoltChargingWidget()
        VoltLockWidget()
    }
}

struct VoltLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoltLiveAttributes.self) { context in
            VoltLiveLockScreen(key: context.attributes.key, state: context.state, stale: context.isStale)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            let stale = context.isStale
            let cap = VoltLiveStyle.islandLargest
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VoltLiveIcon(state: context.state, stale: stale).font(.title2).padding(.leading, 4).dynamicTypeSize(...cap)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VoltLiveCompactReading(state: context.state, stale: stale).padding(.trailing, 4).dynamicTypeSize(...cap)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.lost(stale) ? context.state.lostTitle(stale) : context.state.title)
                        .font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline))
                        .lineLimit(2)
                        .dynamicTypeSize(...cap)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ViewThatFits(in: .horizontal) {
                        VoltLiveExpandedBottom(key: context.attributes.key, state: context.state, stale: stale, stacked: false)
                        VoltLiveExpandedBottom(key: context.attributes.key, state: context.state, stale: stale, stacked: true)
                    }
                    .dynamicTypeSize(...cap)
                }
            } compactLeading: {
                VoltLiveIcon(state: context.state, stale: stale, dial: false).dynamicTypeSize(...cap)
            } compactTrailing: {
                VoltLiveCompactReading(state: context.state, stale: stale).dynamicTypeSize(...cap)
            } minimal: {
                VoltLiveIcon(state: context.state, stale: stale).dynamicTypeSize(...cap)
            }
            .keylineTint(VoltLiveStyle.accent)
        }
    }
}
