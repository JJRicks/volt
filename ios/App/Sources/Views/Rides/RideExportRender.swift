// Renders of Export ride data (-voltRender ride-export-all | ride-export-fewer): the ride's details with the sheet
// open, for a ride with a synthetic phone recording (every format) and for one without (the scooter's files only).
// The synthetic track is in the open Pacific, nowhere near anywhere anyone lives. Debug builds only.

import Foundation

enum RideExportRender {
    #if DEBUG
    static var scene: String? {
        guard let s = UserDefaults.standard.string(forKey: "voltRender"), s.hasPrefix("ride-export") else { return nil }
        return s
    }
    /// -voltRender ride-chart-full…: the ride's details with the full chart open.
    static var chartScene: Bool { UserDefaults.standard.string(forKey: "voltRender")?.hasPrefix("ride-chart-full") ?? false }
    /// …-zoomed: a quarter of the ride, a sample inspected in the middle.
    static var chartZoomed: Bool { chartScene && (UserDefaults.standard.string(forKey: "voltRender")?.contains("zoomed") ?? false) }
    #else
    static var scene: String? { nil }
    static var chartScene: Bool { false }
    static var chartZoomed: Bool { false }
    #endif

    /// With "ride-export-all", writes a synthetic phone recording (Android's PhoneRideStore files) beside the ride.
    static func seed(_ id: String, in rides: RideController) {
        #if DEBUG
        guard scene == "ride-export-all" else { return }
        let dir = rides.phoneDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var lines = ["event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j", "START,1799999400000,5000,"]
        var motion = ["monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,earth_east_mps2,"
            + "earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy"]
        for i in 0..<120 {
            let wall = 1_799_999_401_000 + Int64(i) * 1000, mono = 6000 + Int64(i) * 1000
            let lat = 0.5 + Double(i) * 0.00003, lon = -150.25 + Double(i) * 0.00002
            lines.append("GPS,\(wall),\(mono),\(lat),\(lon),4.0,3.5,0.4,,2.5")
            lines.append("PRESSURE,\(wall + 200),\(mono + 200),\(1013.25 - Double(i) * 0.01)")
            motion.append("\(mono),0.1,0.2,9.8,0.1,0.2,0.0,0.1,0.2,0.0,0,0,0,1,3")
        }
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent(id + "-phone.csv"))
        try? Data((motion.joined(separator: "\n") + "\n").utf8).write(to: dir.appendingPathComponent(id + "-motion.csv"))
        #endif
    }
}
