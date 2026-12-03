// The activity's one button. A LiveActivityIntent runs in the app's process (iOS launches it in the background if
// needed), so the app's handler does the work through its existing paths: the ride controller's stop, the existing
// disconnect, the charge schedule hub's Schedule now and Cancel test. The extension only names the intent.

import AppIntents
import Foundation

struct VoltLiveActionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Volt"
    static var openAppWhenRun = false
    static var isDiscoverable = false

    /// OngoingNotice.Action's raw value.
    @Parameter(title: "Action") var action: String
    /// The activity's key (VoltLiveAttributes.key): the action acts only for that hold.
    @Parameter(title: "Key") var key: String

    init() {}
    init(action: String, key: String) { self.action = action; self.key = key }

    func perform() async throws -> some IntentResult {
        await VoltLiveActions.run(action: action, key: key)
        return .result()
    }
}

/// Set by the app at launch (LiveActivities); nil in the extension, where the intent never runs.
enum VoltLiveActions {
    @MainActor static var handler: ((_ action: String, _ key: String) async -> Void)?
    @MainActor static func run(action: String, key: String) async { await handler?(action, key) }
}
