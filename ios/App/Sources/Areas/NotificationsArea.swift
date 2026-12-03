// Notifications: no page of their own; at the root, a tapped notice opens its page (NoticeTaps).

import SwiftUI

final class NotificationsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in NoticeTapsRoot(content: content) }
    }
}

private struct NoticeTapsRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    var body: some View { content.modifier(NoticeTaps(notices: model.notices, model: model, router: router)) }
}
