// The VoltLive widget extension: Volt's Live Activity (Android's ongoing notice 71) on the lock screen and in the
// Dynamic Island. It only draws what the app put in the activity's state (Live/Shared).

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VoltLiveBundle: WidgetBundle {
    var body: some Widget { VoltLiveWidget() }
}

struct VoltLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoltLiveAttributes.self) { context in
            VoltLiveLockScreen(key: context.attributes.key, state: context.state, stale: context.isStale)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            let stale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VoltLiveIcon(state: context.state, stale: stale).font(.title2).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VoltLiveCompactReading(state: context.state, stale: stale).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(stale ? context.state.staleTitle : context.state.title)
                        .font(VoltLiveStyle.saira(16, "Saira-SemiBold", relativeTo: .headline))
                        .lineLimit(2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            VoltLiveDetail(state: context.state, stale: stale)
                            if !context.state.scooterName.isEmpty {
                                Text(context.state.scooterName).font(.footnote).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !stale { VoltLiveButton(key: context.attributes.key, state: context.state) }
                    }
                }
            } compactLeading: {
                VoltLiveIcon(state: context.state, stale: stale)
            } compactTrailing: {
                VoltLiveCompactReading(state: context.state, stale: stale)
            } minimal: {
                VoltLiveIcon(state: context.state, stale: stale)
            }
            .keylineTint(VoltLiveStyle.accent)
        }
    }
}
