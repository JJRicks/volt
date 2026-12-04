// Ported from Volt's src/com/jjricks/volt/DefaultDashboard.java (the release's Widgets Home: overview, lock bar, reading
// and setting tiles, the recorder and Usable ride energy, five columns) and AllWidgetsDashboard.java (the optional "All
// widgets" example saved in slot 3, one widget of every type laid out at every width). Ids come from the config's
// sources. Parity: ios/Parity/dashboard-v1.json ("configs": the first dashboard, each model's, the example).

import Foundation

public enum DefaultDashboard {
    public static let columns = 5

    public static func create(_ newId: () -> String) -> [DashboardConfig.Widget] {
        var result: [DashboardConfig.Widget] = []
        let overview = add(&result, newId, "overview", "Scooter overview", 86_400_000, stack(0, 4, 0, 0, 3, 4))
        overview.keys = ["odometer_km", "driving_mode"]
        let lock = add(&result, newId, "lockbar", "Lock bar", 86_400_000, stack(4, 1, 0, 4, 3, 1))
        lock.showDisconnect = false
        let readings = add(&result, newId, "tiles", "Reading tiles", 86_400_000, stack(5, 2, 3, 0, 3, 2))
        readings.keys = ["power_w", "temperature_c", "battery_health_percent"]
        let settings = add(&result, newId, "shortcuts", "Setting tiles", 86_400_000, stack(7, 1, 3, 2, 3, 1))
        settings.quickActions = ModelTiles.defaultTiles
        _ = add(&result, newId, "ride", "Ride recorder", 86_400_000, stack(8, 1, 3, 3, 3, 1))
        // Six columns clear the overview/lock stack before spanning the whole grid.
        _ = add(&result, newId, "capacity", "Usable ride energy", 90 * 86_400_000, stack(9, 4, 0, 5, 6, 4))
        setExpandedLayouts(result)
        return result
    }

    /// Wide Home: overview and readings above full-width controls and Usable ride energy.
    static func setExpandedLayouts(_ widgets: [DashboardConfig.Widget]) {
        for columns in 1...DashboardConfig.maxColumns {
            if columns == 1 {
                for w in widgets { w.setLayout(true, columns, w.layouts[columns]!) }
                continue
            }
            let overviewWidth = max(1, min(columns - 1, (columns * 3 + 2) / 5))
            for w in widgets {
                let cell: DashboardLayout.Cell
                switch w.type {
                case "overview": cell = DashboardLayout.Cell(w.id, 0, 0, overviewWidth, 4)
                case "tiles": cell = DashboardLayout.Cell(w.id, overviewWidth, 0, columns - overviewWidth, 4)
                case "capacity": cell = DashboardLayout.Cell(w.id, 0, 7, columns, 4)
                default:
                    let row = w.type == "lockbar" ? 4 : w.type == "shortcuts" ? 5 : 6
                    cell = DashboardLayout.Cell(w.id, 0, row, columns, 1)
                }
                w.setLayout(true, columns, cell)
            }
        }
    }

    /// Full width at row y for one to five columns, then the given six-column cell: {columns, x, y, w, h}.
    static func stack(_ y: Int, _ h: Int, _ x6: Int, _ y6: Int, _ w6: Int, _ h6: Int) -> [[Int]] {
        var placements: [[Int]] = []
        for columns in 1...5 { placements.append([columns, 0, y, columns, h]) }
        placements.append([6, x6, y6, w6, h6])
        return placements
    }

    static func add(_ result: inout [DashboardConfig.Widget], _ newId: () -> String, _ type: String, _ title: String,
                    _ windowMs: Int64, _ placements: [[Int]]) -> DashboardConfig.Widget {
        let w = DashboardConfig.Widget(id: newId(), type: type)
        w.title = title
        w.metric = "power_w"
        w.note = ""
        w.color = 0
        w.windowMs = windowMs
        w.minimum = 0
        w.maximum = 100
        w.advertisedWh = 0
        w.showDisconnect = true
        w.absoluteAxis = false
        w.keys = ["remaining_range_km", "power_w", "battery_health_percent", "temperature_c"]
        w.quickActions = ["lights", "controls", "stats", "rides"]
        for p in placements { w.layouts[p[0]] = DashboardLayout.Cell(w.id, p[1], p[2], p[3], p[4]) }
        result.append(w)
        return w
    }
}

public enum AllWidgetsDashboard {
    public static let columns = 6
    static let day: Int64 = 86_400_000
    /// The example's own titles and note, saved in English (data).
    static let speedTitle = "Speed", batteryChargeTitle = "Battery charge", electricalTitle = "Electrical readings"
    static let batteryPowerTitle = "Battery power", chargeHistoryTitle = "Charge history", noteText = "Check tyre pressure"

    /// One of the example's own widgets (an example id).
    public static func isExample(_ widget: DashboardConfig.Widget?) -> Bool { widget.map { DashboardExampleIds.is($0.id) } ?? false }

    /// The current language's name for one of the example's own titles, while the example's widget still holds it.
    public static func exampleTitle(_ widget: DashboardConfig.Widget) -> String? {
        guard isExample(widget) else { return nil }
        let key: String?
        switch widget.type {
        case "gauge": key = widget.title == speedTitle ? "dashboard_model_example_speed" : nil
        case "metric": key = widget.title == batteryChargeTitle ? "dashboard_model_example_battery_charge" : nil
        case "readings": key = widget.title == electricalTitle ? "dashboard_model_example_electrical" : nil
        case "live": key = widget.title == batteryPowerTitle ? "dashboard_model_example_battery_power" : nil
        case "history": key = widget.title == chargeHistoryTitle ? "dashboard_model_example_charge_history" : nil
        default: key = nil
        }
        return key.map { TextCatalog.string($0) }
    }

    /// The current language's example note, while the example's own note widget still holds it.
    public static func exampleNote(_ widget: DashboardConfig.Widget) -> String? {
        isExample(widget) && widget.type == "note" && widget.note == noteText ? TextCatalog.string("dashboard_model_example_note") : nil
    }

    public static func create(_ newExampleId: () -> String) -> [DashboardConfig.Widget] {
        var result: [DashboardConfig.Widget] = []
        func add(_ type: String) -> DashboardConfig.Widget {
            let w = DashboardConfig.Widget(id: newExampleId(), type: type)
            result.append(w)
            return w
        }
        let scooter = add("scooter"), lock = add("lock"), battery = add("battery"), quick = add("quick")
        let gauge = add("gauge")
        gauge.title = speedTitle; gauge.metric = "speed_kmh"; gauge.maximum = 50
        let metric = add("metric")
        metric.title = batteryChargeTitle; metric.metric = "battery_percent"
        let ride = add("ride"), trip = add("trip")
        let readings = add("readings")
        readings.title = electricalTitle
        readings.keys = ["voltage_v", "current_a", "power_w", "temperature_c"]
        let live = add("live")
        live.title = batteryPowerTitle; live.metric = "power_w"; live.windowMs = 2 * 60_000
        let history = add("history")
        history.title = chargeHistoryTitle; history.metric = "battery_percent"; history.windowMs = 7 * day
        let health = add("health")
        health.windowMs = 30 * day
        let capacity = add("capacity")
        capacity.windowMs = 90 * day
        let charging = add("charging")
        let note = add("note")
        note.title = "Note"
        note.note = noteText
        let lockbar = add("lockbar"), overview = add("overview"), tiles = add("tiles"), shortcuts = add("shortcuts")

        var y = 0
        let singleHeights = [3, 4, 4, 4, 3, 3, 3, 4, 5, 4, 4, 5, 5, 4, 3, 1, 4, 2, 1]
        for (i, w) in result.enumerated() {
            row(1, y, singleHeights[i], [1], [w])
            y += singleHeights[i]
        }
        row(2, 0, 3, [2], [scooter])
        row(2, 3, 4, [1, 1], [lock, battery])
        row(2, 7, 4, [2], [quick])
        row(2, 11, 3, [1, 1], [gauge, metric])
        row(2, 14, 2, [2], [ride])
        row(2, 16, 4, [2], [trip])
        row(2, 20, 5, [2], [readings])
        row(2, 25, 4, [2], [live])
        row(2, 29, 4, [2], [history])
        row(2, 33, 5, [2], [health])
        row(2, 38, 5, [2], [capacity])
        row(2, 43, 4, [2], [charging])
        row(2, 47, 3, [2], [note])
        row(2, 50, 1, [2], [lockbar])
        row(2, 51, 4, [2], [overview])
        row(2, 55, 2, [2], [tiles])
        row(2, 57, 1, [2], [shortcuts])

        row(3, 0, 4, [2, 1], [scooter, lock])
        row(3, 4, 4, [1, 2], [battery, quick])
        row(3, 8, 3, [1, 1, 1], [gauge, metric, ride])
        row(3, 11, 4, [3], [live])
        row(3, 15, 5, [1, 2], [trip, readings])
        row(3, 20, 4, [3], [history])
        row(3, 24, 5, [3], [health])
        row(3, 29, 5, [3], [capacity])
        row(3, 34, 4, [2, 1], [charging, note])
        row(3, 38, 1, [3], [lockbar])
        row(3, 39, 4, [3], [overview])
        row(3, 43, 2, [3], [tiles])
        row(3, 45, 1, [3], [shortcuts])

        for columns in [4, 5] {
            let left = (columns + 1) / 2, right = columns - left
            row(columns, 0, 4, [left, right], [scooter, lock])
            row(columns, 4, 4, [left, right], [battery, quick])
            row(columns, 8, 3, [right, left], [gauge, metric])
            row(columns, 11, 2, [columns], [ride])
            row(columns, 13, 5, [right, left], [trip, readings])
            row(columns, 18, 5, [left, right], [live, history])
            row(columns, 23, 6, [left, right], [health, capacity])
            row(columns, 29, 4, [left, right], [charging, note])
            row(columns, 33, 1, [columns], [lockbar])
            row(columns, 34, 4, [columns], [overview])
            row(columns, 38, 2, [columns], [tiles])
            row(columns, 40, 1, [columns], [shortcuts])
        }
        row(6, 0, 4, [4, 2], [scooter, lock])
        row(6, 4, 4, [3, 3], [battery, quick])
        row(6, 8, 3, [2, 2, 2], [gauge, metric, ride])
        row(6, 11, 5, [3, 3], [trip, readings])
        row(6, 16, 5, [3, 3], [live, history])
        row(6, 21, 6, [3, 3], [health, capacity])
        row(6, 27, 4, [3, 3], [charging, note])
        row(6, 31, 1, [3, 3], [lockbar, shortcuts])
        row(6, 32, 4, [3, 3], [overview, tiles])
        return result
    }

    static func row(_ columns: Int, _ y: Int, _ height: Int, _ spans: [Int], _ widgets: [DashboardConfig.Widget]) {
        var x = 0
        for (i, w) in widgets.enumerated() {
            w.layouts[columns] = DashboardLayout.Cell(w.id, x, y, spans[i], height)
            x += spans[i]
        }
    }
}
