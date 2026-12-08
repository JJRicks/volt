// Service (HubPages.SERVICE) and its Maintenance reminders (HubPages.SERVICE_MAINTENANCE). Maintenance's sheets open
// from the root, so a rebuilt page stack never closes them.

import SwiftUI
import VoltKit

extension Route {
    static let service = Route(HubPages.service)
    static let maintenance = Route(HubPages.serviceMaintenance)
    static let reports = Route(HubPages.serviceReports)
}

extension Router {
    /// Maintenance's open sheet, presented from the root.
    var maintenanceSheet: MaintenanceSheet? {
        get { sheets["maintenance"]?.base as? MaintenanceSheet }
        set { sheets["maintenance"] = newValue.map(AnyHashable.init) }
    }
    /// The report email sheet (Report an issue), presented from the root.
    var reportDraft: ReportDraft? {
        get { sheets["report"]?.base as? ReportDraft }
        set { sheets["report"] = newValue.map(AnyHashable.init) }
    }
}

final class ServiceArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.service.page) { _ in ServiceView() }
        r.page(Route.maintenance.page) { _ in MaintenanceScreenView() }
        r.root { content in MaintenanceRootSheet(content: content) }
        r.page(Route.reports.page) { _ in IssueReportsView() }
        r.root { content in ReportRootSheet(content: content) }
        r.page(Route.compatibility.page) { route in CompatibilityView(recovery: route.item == Route.compatibilityReview.item) }
        r.root { content in CompatRootSheet(content: content) }
        r.root { content in ConnectReportRoot(content: content) } // Couldn't connect (Views/Service/ConnectReportViews.swift)
        r.subject(HubPages.service, opens: .service, summary: { $0.serviceSummary() }, dot: { $0.serviceDue() })
        #if DEBUG
        r.scene(where: { $0.hasPrefix("compat") }) { s, model, router in
            // Compatibility test: "compat-page" not connected, "compat-results" (and "compat-preview") after a check on the
            // simulated scooter, "compat-invite" and "compat-picker" Help support your model's sheet (synthetic Model ID).
            router.path = [.service, .compatibility]
            if s == "compat-invite" { router.compatFlow = CompatFlow(model: "39991", scooter: nil, invite: true, finished: nil) }
            // "compat-modes": the "Name your drive modes" step on the simulated scooter, which reports its drive mode.
            if s == "compat-modes" {
                _ = model.startSimulation()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { router.renderDriveModes = true }
                return
            }
            guard s == "compat-results" || s == "compat-preview" || s == "compat-picker" else { return }
            let c = model.startSimulation()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                // Every read answers (the simulated scooter leaves four silent), so the check ends after its 10 s window.
                if let scooter = c.simulationScene?.scooter {
                    scooter.replies[.history] = [0, 0, 0]; scooter.replies[.faults] = [3]
                    scooter.replies[.drive] = [0, 1, 2, 3, 4]; scooter.replies[.batterySerial] = [0] + Array(repeating: 0x30, count: 12)
                }
                _ = model.startCompatibilityCheck()
            }
            // "Which scooter is this?" from the finished check's Email to Volt.
            // It opens once the check has finished (looked for every half second), never on a check still running.
            if s == "compat-picker" {
                func openWhenFinished() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard !c.checking, let report = c.compatibilityReport() else { return openWhenFinished() }
                        router.compatFlow = CompatFlow(model: "39991", scooter: c.scooterID, invite: false, finished: report)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { openWhenFinished() }
            }
        }
        r.scene(where: { $0.hasPrefix("connect-report") }, savedScooters: true) { _, _, router in
            // Couldn't connect's sheet on Home: the offer ("connect-report-offer") and the model question ("-picker").
            router.path = []
        }
        r.scene(where: { $0.hasPrefix("report") }, savedScooters: true) { s, model, router in
            // Issue reports, the email sheet ("report-sheet") and its preview ("report-preview").
            router.path = [.service, .reports]
            if s != "report-page" { router.reportDraft = ReportDraft.issue(model) }
        }
        r.scene(where: { $0.hasPrefix("service") || $0.hasPrefix("maintenance") }, savedScooters: true) { s, model, router in
            // Service and Maintenance with made-up reminders (MaintenanceRenderSeed); "-off" with reminders off.
            MaintenanceRenderSeed.seed(model, on: !s.hasSuffix("-off"), reminders: s != "maintenance-manual")
            router.path = s.hasPrefix("service") ? [.service] : [.service, .maintenance]
            if s == "maintenance-detail" { router.maintenanceSheet = .detail("brakes") }
            if s == "maintenance-done" { router.maintenanceSheet = .markDone("brakes") }
            if s == "maintenance-add" { router.maintenanceSheet = .add(nil) }
            if s == "maintenance-delete" { router.maintenanceSheet = .delete("brakes") }
            if s == "maintenance-snooze" { router.maintenanceSheet = .snooze("brakes") }
            if s == "maintenance-edit" { router.maintenanceSheet = .edit("brakes") }
            if s == "maintenance-add-manual" { router.maintenanceSheet = .add(MaintenanceDefaults.brakes) }
        }
        #endif
    }
}

private struct MaintenanceRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var router: Router
    var body: some View { content.sheet(item: $router.maintenanceSheet) { MaintenanceSheetView(which: $0) } }
}

private struct ReportRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var router: Router
    var body: some View { content.sheet(item: $router.reportDraft) { ReportSheet(draft: $0) } }
}
