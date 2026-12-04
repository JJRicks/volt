// DashboardParityTests' replay of the editing steps in ios/Parity/dashboard-v1.json (tests/ParityExportDashboard.java,
// "Editing"): gestures, the edit actions, saved layouts and DashboardEditHistory on its own, each giving the same result
// and stored values as the Java.

import Foundation
@testable import VoltKit

final class DashboardEditReplay {
    var history: DashboardEditHistory?
    var gesture: DashboardEdits.Gesture?
    var widget: DashboardConfig.Widget?
    var width: Float = 0, scale: Float = 1
    var snaps: [DashboardEditHistory.Snapshot] = []

    static func text(_ cells: [DashboardLayout.Cell]) -> String {
        cells.map { "\($0.id) \($0.x) \($0.y) \($0.w) \($0.h)" }.joined(separator: ";")
    }

    static func cellText(_ c: DashboardLayout.Cell) -> String { "\(c.id):\(c.x),\(c.y),\(c.w),\(c.h)" }

    static func bank(_ config: DashboardConfig, _ columns: Int) -> String {
        text(config.widgets.compactMap { config.widgetLayouts($0)[columns] })
    }

    func state(_ config: DashboardConfig) -> String {
        let undo = history?.canUndo == true ? "U" : "-"
        let redo = history?.canRedo == true ? "R" : "-"
        return undo + redo + " " + config.widgetsJson()
    }

    static func grid(_ a: [String], from i: Int) -> DashboardEdits.GridContext {
        DashboardEdits.GridContext(columns: Int(a[i])!, widthDp: Float(a[i + 1])!, textScale: Float(a[i + 2])!)
    }

    static func displayed(_ config: DashboardConfig, _ g: DashboardEdits.GridContext) -> [DashboardLayout.Cell] {
        config.layout(g.columns, nil, availableWidthDp: g.widthDp, gapDp: 10, textScale: g.textScale)
    }

    static func words(_ s: String) -> String { s.replacingOccurrences(of: "_", with: " ") }

    /// One step; nil for a step this replay doesn't know.
    func run(_ a: [String], _ config: DashboardConfig!) throws -> String? {
        if let r = try historyStep(a, config) { return r }
        if let r = gestureStep(a, config) { return r }
        if let r = actionStep(a, config) { return r }
        return rawStep(a, config)
    }

    private func historyStep(_ a: [String], _ config: DashboardConfig!) throws -> String? {
        switch a[0] {
        case "history":
            let limit = a.count > 1 ? Int(a[1])! : DashboardEditHistory.maxSteps
            guard let made = try? DashboardEditHistory(limit: limit) else { return "invalid" }
            history = made
            return "ok"
        case "undo": return "\(try history!.undo(config)) \(config.columnPreference()) " + state(config)
        case "redo": return "\(try history!.redo(config)) \(config.columnPreference()) " + state(config)
        case "clear": history!.clear(); return state(config)
        case "snap": snaps.append(DashboardEditHistory.capture(config)); return String(snaps.count - 1)
        case "snapcols": snaps.append(DashboardEditHistory.captureWithColumns(config)); return String(snaps.count - 1)
        case "record":
            guard let recorded = try? history!.record(snaps[Int(a[1])!], config) else { return "rejected " + state(config) }
            return "\(recorded) " + state(config)
        default: return nil
        }
    }

    private func gestureStep(_ a: [String], _ config: DashboardConfig!) -> String? {
        switch a[0] {
        case "begin":
            let w = config.widgets[Int(a[1])!]
            let columns = Int(a[2])!
            width = Float(a[4])!; scale = Float(a[5])!
            let shown = config.layout(columns, nil, availableWidthDp: width, gapDp: 10, textScale: scale)
            gesture = DashboardEdits.begin(config, w, columns: columns, displayed: shown, resize: a[3] == "resize")
            widget = w
            return DashboardEditReplay.text(gesture!.snapshot) + " " + DashboardEditReplay.cellText(gesture!.origin)
        case "drag", "stretch":
            var g = gesture!
            let target: DashboardLayout.Cell
            if a[0] == "drag" {
                target = DashboardEdits.moveTarget(g, column: Int(a[1])!, row: Int(a[2])!)
            } else {
                let w = widget!, columns = g.columns, gridWidth = width
                let minimum = w.minimumWidth(columns, gridWidth, 10, scale)
                target = DashboardEdits.resizeTarget(g, dw: Int(a[1])!, dh: Int(a[2])!, minimumWidth: minimum) { cellsWide in
                    let column: Float = (gridWidth + 10) / Float(columns)
                    return w.minimumHeight(Float(cellsWide) * column - 10)
                }
            }
            let changed = DashboardEdits.update(config, &g, target)
            gesture = g
            return "\(changed) " + DashboardEditReplay.cellText(target) + " " + DashboardEditReplay.bank(config, g.columns)
        case "finish":
            let g = gesture!
            let recorded = DashboardEdits.finish(config, g, commit: a[1] == "commit", history: history!)
            gesture = nil
            return "\(recorded) " + DashboardEditReplay.bank(config, g.columns) + " " + state(config)
        default: return nil
        }
    }

    private func actionStep(_ a: [String], _ config: DashboardConfig!) -> String? {
        switch a[0] {
        case "add":
            let added = DashboardEdits.add(config, config.newWidget(a[1]), grid: DashboardEditReplay.grid(a, from: 2), history: history!)
            return "\(added) " + state(config)
        case "duplicate":
            let copy = DashboardEdits.duplicate(config, config.widgets[Int(a[1])!], grid: DashboardEditReplay.grid(a, from: 2), history: history!)
            return (copy == nil ? "refused " : "copied ") + state(config)
        case "remove":
            DashboardEdits.remove(config, config.widgets[Int(a[1])!], history: history!)
            return state(config)
        case "size", "position":
            let g = DashboardEditReplay.grid(a, from: 4)
            let shown = DashboardEditReplay.displayed(config, g)
            let w = config.widgets[Int(a[1])!]
            if a[0] == "size" {
                DashboardEdits.resize(config, w, w: Int(a[2])!, h: Int(a[3])!, grid: g, displayed: shown, history: history!)
            } else {
                DashboardEdits.move(config, w, column: Int(a[2])!, row: Int(a[3])!, grid: g, displayed: shown, history: history!)
            }
            return DashboardEditReplay.bank(config, g.columns) + " " + state(config)
        case "defaults":
            let recorded = DashboardEdits.restoreDefaults(config, history: history!)
            return "\(recorded) \(config.columnPreference()) " + state(config)
        case "restoreEdit":
            return "\(DashboardEdits.restoreSlot(config, Int(a[1])!, history: history!)) " + state(config)
        case "chooseColumns":
            DashboardEdits.chooseColumns(config, Int(a[1])!)
            return String(config.columnPreference())
        default: return nil
        }
    }

    private func rawStep(_ a: [String], _ config: DashboardConfig!) -> String? {
        switch a[0] {
        case "title":
            config.widgets[Int(a[1])!].title = DashboardEditReplay.words(a[2])
            return state(config)
        case "cell":
            let w = config.widgets[Int(a[1])!]
            let cell = DashboardLayout.Cell(w.id, Int(a[3])!, Int(a[4])!, Int(a[5])!, Int(a[6])!)
            w.setLayout(a.count > 7 && a[7] == "expanded", Int(a[2])!, cell)
            return state(config)
        case "swap":
            config.widgets.swapAt(Int(a[1])!, Int(a[2])!)
            return state(config)
        case "drop":
            config.widgets.remove(at: Int(a[1])!)
            return state(config)
        case "slotName":
            let index = Int(a[3])!
            let typed = a[1] == "-" ? "" : DashboardEditReplay.words(a[1])
            let shown = a[2] == "-" ? "" : DashboardEditReplay.words(a[2])
            return config.slotNameToSave(typed, shown, config.slot(index), index) ?? "null"
        default: return nil
        }
    }
}
