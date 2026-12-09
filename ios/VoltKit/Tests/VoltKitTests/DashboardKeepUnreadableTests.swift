// An unreadable stored dashboard is kept until the rider changes something (DashboardConfig.keepingUnreadable, as
// tests/DashboardConfigKeepTest.java): the fallback's widgets keep their ids across rebuilds, and learning the model
// (the app's saveMovingAlong, DashboardScreen.reconcileModelTiles) never saves over the stored form.

import XCTest
@testable import VoltKit

final class DashboardKeepUnreadableTests: XCTestCase {
    private let unreadable = "{not a dashboard"

    private func store(_ stored: String, profile: String) -> MemoryDashboardStore {
        let store = MemoryDashboardStore()
        store.values["dashboard_v1_" + profile] = .string(stored)
        store.values[DashboardConfig.columnKey] = .int(3)
        store.values["dashboard_empty_example_v1_" + profile] = .bool(true)
        return store
    }

    func testFallbackIdsAreStableAcrossRebuilds() {
        let s = store(unreadable, profile: "p1")
        let first = DashboardConfig(store: s, profileId: "p1")
        let again = DashboardConfig(store: s, profileId: "p1", expanded: true)
        XCTAssertTrue(first.keepingUnreadable)
        let ids = first.widgets.map(\.id)
        XCTAssertEqual(ids, again.widgets.map(\.id))
        XCTAssertEqual(ids.first, DashboardConfig.fallbackId + "0")
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(s.values["dashboard_v1_p1"], .string(unreadable))
        // Restore defaults saves fresh random ids.
        first.reset()
        XCTAssertFalse(first.widgets[0].id.hasPrefix(DashboardConfig.fallbackId))
    }

    func testLearningTheModelKeepsTheStoredForm() {
        let s = store(unreadable, profile: "p2")
        let config = DashboardConfig(store: s, profileId: "p2")
        let model = Array(ModelTiles.defaultTiles.reversed())
        XCTAssertNotEqual(model, ModelTiles.defaultTiles)
        XCTAssertTrue(config.adaptSettingTiles(model))
        DashboardRestoreUndo.saveMovingAlong(config)
        XCTAssertEqual(s.values["dashboard_v1_p2"], .string(unreadable))
        XCTAssertTrue(config.keepingUnreadable)
        // The rider's own change still saves.
        config.save()
        XCTAssertFalse(config.keepingUnreadable)
        XCTAssertEqual(s.values["dashboard_v1_p2"], .string(config.widgetsJson()))
    }

    func testReadableDashboardStillSavesWhenTheModelIsLearned() {
        let s = MemoryDashboardStore()
        let config = DashboardConfig(store: s, profileId: "p3")
        XCTAssertFalse(config.keepingUnreadable)
        let model = Array(ModelTiles.defaultTiles.reversed())
        XCTAssertTrue(config.adaptSettingTiles(model))
        DashboardRestoreUndo.saveMovingAlong(config)
        XCTAssertEqual(s.values["dashboard_v1_p3"], .string(config.widgetsJson()))
    }
}
