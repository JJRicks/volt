// What a tapped notice opens (MainActivity's onCreate and onNewIntent), whether Volt was running, suspended or ended:
// iOS hands the tap to SystemNoticeCenter's delegate, set at launch, and the root opens its page here.
//
// - Maintenance (MaintenanceNotices.tapped, MaintenanceNotify.route): the selected scooter's notice opens Service ›
//   Maintenance reminders; another saved scooter's says which ("Maintenance is due on …") and never switches scooters;
//   a scooter no longer saved opens Volt as it was.
// - The schedule test's result: the Battery & charging page of the scooter it is about, where its result shows (Android
//   shows that dialog over whatever page; the iPhone's is on the Battery page).
// - The rest open Volt as it was (Android's openVolt); a missed start's alert shows at the root by itself.
// - A page opened while riding mode is up opens under it, and leaving riding mode lands there, not on Home (Android
//   defers the maintenance tap until riding mode closes: pendMaintenance).

import SwiftUI
import VoltKit

struct NoticeTaps: ViewModifier {
    @ObservedObject var notices: Notices
    let model: AppModel
    let router: Router

    func body(content: Content) -> some View {
        content.onChange(of: notices.opened, initial: true) { _, opened in
            guard let opened else { return }
            notices.opened = nil
            NoticeTaps.route(opened, model: model, router: router)
        }
    }

    /// `riding`: riding mode's host, told when a page opens under it (tests: their own host).
    static func route(_ opened: Notices.Opened, model: AppModel, router: Router, riding: RidingHost = .shared) {
        switch opened.kind {
        case .maintenance:
            let saved = model.saved.map(\.id.uuidString)
            switch MaintenanceNotify.route(opened.scope, model.activeScooter?.id.uuidString, saved) {
            case .openPage:
                // A deliberate route beats an expired return (MainActivity.showMaintenanceFromNotice: clearAway).
                MainActor.assumeIsolated { SubPageAway.shared.clearAway() }
                router.maintenanceSheet = nil
                router.settingsSheet = nil
                router.chargeRecordAsking = false
                router.path = [.service, .maintenance]
                // Opened under riding mode: closing it lands here, not on Home (Android's deferred maintenance tap).
                riding.noticeOpenedPage(router.path)
            case .other:
                let profile = MaintenanceKeeper.profileOf(opened.scope)
                let name = model.saved.first { $0.id.uuidString == profile }.map(model.displayName) ?? ""
                model.rides.notify(L.maintenanceNoticeOther(name))
            case .none:
                break
            }
        case .scheduleTest:
            // Its sheets cleared as the maintenance route clears them (#721 r1 gate 2; Record this charge's question,
            // #835 r1, else the result dialog waits behind it); the result dialog comes from
            // this process's result, or from the notice's own words after iOS ended Volt (gate 3).
            if opened.scope == model.chargeSchedule.scope() {
                MainActor.assumeIsolated { SubPageAway.shared.clearAway() }
                router.maintenanceSheet = nil
                router.settingsSheet = nil
                router.chargeRecordAsking = false
                model.chargeSchedule.testNoticeTapped(opened)
                router.path = [.battery]
                riding.noticeOpenedPage(router.path)
            }
        case .autoStop, .chargeDone, .missedStart, .chargeAlert, .alertPaused, .chargeLive, .autoExport:
            break
        }
    }
}

/// Android's "Notifications are off" line with its Allow: shown where a feature needs notifications and they aren't on.
/// Allow asks iOS the first time (the rider's own tap) and opens iOS's Settings for Volt after that.
struct NotificationsOffLine: View {
    @ObservedObject var notices: Notices

    var body: some View {
        if !notices.allowed {
            HStack(spacing: 12) {
                Text(L.notificationsOff)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(L.notificationsAllow) { notices.allowTapped() }
                    .font(VoltType.caption.font.weight(.semibold))
                    .foregroundStyle(VoltPalette.accentText)
                    .accessibilityHint(L.notificationsAllowDescription)
            }
            .accessibilityIdentifier("notifications_off")
        }
    }
}
