// The full chart's data (RidesScreen.loadFull): every kept point of the finished ride (RideStore.fullDetail, with its
// FAST samples merged into Power, Wheel speed and Voltage: RideChartData+Fast.swift), built as
// the full chart builds it (RidesScreen.java:1379, RideChartData.forRide with the ride's summary): regen inferred over
// the whole ride on an unsigned one, then GPS accuracy, Battery temperature (#969, from the replay's own points) and the
// distance line. The journal's
// place is taken on the rides queue (quick); the replay runs on the chart queue (Android's chartLoader), so a stop's
// queue.sync never waits behind it. Leaving the chart cancels it without a late answer. The ride's phone journal, when it
// has one, is read whole there too (after any phone recorder still finishing it has drained) and drawn with every fix.
// As Android's loadFull reads the ride and its phone journal in one try (RidesScreen.java:1576-1606), a phone journal that
// is there but can't be read fails the whole load (nil: the chart keeps its preview and offers Preview · Retry); a ride
// with no phone journal loads without one.

import Foundation
import VoltKit

extension RideController {
    static let chartQueue = DispatchQueue(label: "volt.ride-chart", qos: .userInitiated)

    func loadFullChart(_ id: String, miles: Bool, inferRegen: Bool, ride: RideStore.Summary? = nil, temperatureUnit: String? = nil,
                       done: @escaping (_ series: [RideChartData.Series]?) -> Void) -> TrendLoad {
        let load = TrendLoad()
        let phone = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        let recorder = self.phone
        queue.async { [self] in
            guard !load.cancelled else { return }
            recorder?.drain()
            let source = try? library?.fullTrendSource(id)
            RideController.chartQueue.async {
                guard !load.cancelled else { return }
                var series: [RideChartData.Series]?
                let hasPhone = FileManager.default.fileExists(atPath: phone.path)
                let track: PhoneTrack? = hasPhone ? try? PhoneTrack.load(id: id, raw: phone, cancelled: { load.cancelled }) : nil
                // With the ride's FAST samples (2.0.9): Power, Wheel speed and Voltage draw them; other lines as before.
                // An unreadable phone journal fails the load as Android's IOException from loadSnapshot does.
                let phoneRead = !hasPhone || track != nil
                if phoneRead, let source, let detail = try? RideLibrary.fullDetail(source, id: id) {
                    series = RideChartData.forRide(detail: detail, phone: track, miles: miles, inferRegen: inferRegen, ride: ride,
                                                   temperatureUnit: temperatureUnit)
                }
                DispatchQueue.main.async { if !load.cancelled { done(series) } }
            }
        }
        return load
    }
}
