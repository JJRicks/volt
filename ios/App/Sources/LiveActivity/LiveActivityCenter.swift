// The one place Volt talks to ActivityKit, behind LiveActivityCenter so tests run every rule on a stand-in. One
// activity per key (VoltLiveAttributes.key); starting a key that exists updates it instead. Live Activities turned off
// in Settings (or not available): every call is a no-op that changes nothing else.

import ActivityKit
import Foundation

protocol LiveActivityCenter: AnyObject {
    /// iOS allows Volt's Live Activities now (Settings › Volt › Live Activities).
    var enabled: Bool { get }
    /// Starts one (only while Volt is in front, iOS's rule); false when iOS refused.
    @discardableResult
    func start(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date) -> Bool
    func update(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date)
    /// Ends it at once (dismissalPolicy .immediate).
    func end(key: String)
    /// The keys of the activities now up, an earlier run's included.
    func running() -> [String]
    /// The state an activity up now shows (an earlier run's included), nil for none.
    func shown(key: String) -> VoltLiveAttributes.ContentState?
    /// Called (on the main queue) when iOS ends one Volt still holds (eight hours) or the rider dismisses it; never for
    /// one Volt ended itself.
    var onEnded: ((String) -> Void)? { get set }
}

final class SystemLiveActivityCenter: LiveActivityCenter {
    private var activities: [String: Activity<VoltLiveAttributes>] = [:] {
        didSet { for (key, activity) in activities where watched[activity.id] == nil { watch(key, activity) } }
    }
    private var watched: [String: Task<Void, Never>] = [:]
    var onEnded: ((String) -> Void)?

    var enabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func start(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date) -> Bool {
        if activities[key] != nil || adopt(key) { update(key: key, state: state, staleDate: staleDate); return true }
        guard enabled else { return false }
        do {
            let activity = try Activity.request(attributes: VoltLiveAttributes(key: key),
                                                content: ActivityContent(state: state, staleDate: staleDate), pushType: nil)
            activities[key] = activity
            return true
        } catch {
            return false
        }
    }

    func update(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date) {
        guard let activity = activities[key] ?? (adopt(key) ? activities[key] : nil) else { return }
        let content = ActivityContent(state: state, staleDate: staleDate)
        Task { await activity.update(content) }
    }

    func end(key: String) {
        _ = adopt(key)
        guard let activity = activities.removeValue(forKey: key) else { return }
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    func running() -> [String] {
        for activity in Activity<VoltLiveAttributes>.activities where activity.activityState == .active || activity.activityState == .stale {
            activities[activity.attributes.key] = activity
        }
        return Array(activities.keys)
    }

    func shown(key: String) -> VoltLiveAttributes.ContentState? {
        guard let activity = activities[key] ?? (adopt(key) ? activities[key] : nil) else { return nil }
        return activity.content.state
    }

    /// Follows one activity's state: ended or dismissed by iOS or the rider while still Volt's for its key, it is
    /// dropped and reported, so the next hold gets a new one.
    private func watch(_ key: String, _ activity: Activity<VoltLiveAttributes>) {
        let id = activity.id
        watched[id] = Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                await MainActor.run {
                    guard let self else { return }
                    self.watched[id] = nil
                    guard self.activities[key]?.id == id else { return }
                    self.activities[key] = nil
                    self.onEnded?(key)
                }
                return
            }
        }
    }

    /// An earlier run's activity for this key, taken over.
    private func adopt(_ key: String) -> Bool {
        guard let found = Activity<VoltLiveAttributes>.activities.first(where: { $0.attributes.key == key
            && ($0.activityState == .active || $0.activityState == .stale) }) else { return false }
        activities[key] = found
        return true
    }
}
