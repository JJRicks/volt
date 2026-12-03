// The full chart's data (RidesScreen.loadFull): every kept point of the finished ride (RideStore.fullTrend), built as
// the full chart builds it (RidesScreen.java:1379): regen inferred over the whole ride on an unsigned one. The journal's
// place is taken on the rides queue (quick); the replay runs on the chart queue (Android's chartLoader), so a stop's
// queue.sync never waits behind it. Leaving the chart cancels it without a late answer. `phoneLeftOut` says the ride has
// a phone journal (restored from Android) whose GPS lines the iPhone doesn't draw yet, so "All samples" isn't claimed.

import Foundation
import VoltKit

extension RideController {
    static let chartQueue = DispatchQueue(label: "volt.ride-chart", qos: .userInitiated)

    func loadFullChart(_ id: String, miles: Bool, inferRegen: Bool,
                       done: @escaping (_ series: [RideChartData.Series]?, _ phoneLeftOut: Bool) -> Void) -> TrendLoad {
        let load = TrendLoad()
        let phone = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        queue.async { [self] in
            guard !load.cancelled else { return }
            let source = try? library?.fullTrendSource(id)
            RideController.chartQueue.async {
                guard !load.cancelled else { return }
                var series: [RideChartData.Series]?
                if let source, let points = try? RideLibrary.fullTrend(source, id: id) {
                    series = RideChartData.build(points, miles: miles, inferRegen: inferRegen)
                }
                let leftOut = FileManager.default.fileExists(atPath: phone.path)
                DispatchQueue.main.async { if !load.cancelled { done(series, leftOut) } }
            }
        }
        return load
    }
}
