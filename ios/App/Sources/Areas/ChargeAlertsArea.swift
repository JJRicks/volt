// Battery alerts (ChargeAlertHub, ChargeAlertViews): over every page, the alert that fires in sight (Volt's dialog)
// and the alerts sheet (from the Battery page's rows and Home's Alerts action); and their renders (ChargeAlertRenders).
// The rows themselves sit on the Battery page (BatteryView, one line).

import SwiftUI
import VoltKit

final class ChargeAlertsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in ChargeAlertsRoot(content: content) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("alerts-") }) { s, model, router in ChargeAlertRenders.prepare(s, model: model, router: router) }
        #endif
    }
}

private struct ChargeAlertsRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    var body: some View { content.modifier(ChargeAlertDialog(hub: model.chargeAlerts)) }
}
