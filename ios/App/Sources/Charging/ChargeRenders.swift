// DEBUG renders of charging in the app (RenderSetup's -voltRender charging-…): Battery & charging's HISTORY card, Charge
// history & recordings with what Volt has learned, the charge list, a charge's details and the question before a
// recording, over synthetic charges written in Android's journal format (no owner data). Pages open by themselves in
// the order the screen's name asks (ChargeRenders.opens).
#if DEBUG
import Foundation
import SwiftUI
import VoltKit

enum ChargeRenders {
    /// The screens this file renders.
    static func handles(_ screen: String) -> Bool { screen.hasPrefix("charging-history") || screen.hasPrefix("charging-page")
        || screen.hasPrefix("charging-list") || screen.hasPrefix("charging-detail") || screen.hasPrefix("charging-learned")
        || screen == "charging-record" }

    static var screen: String { RenderSetup.current?.screen ?? "" }

    /// Which pages open by themselves: the History page, the list, a charge's details (by its place in the list).
    static var opensPage: Bool {
        screen.hasPrefix("charging-page") || screen.hasPrefix("charging-learned") || opensList || screen == "charging-record"
    }
    static var opensList: Bool { screen.hasPrefix("charging-list") || screen.hasPrefix("charging-detail") }
    static var detailIndex: Int? {
        switch screen {
        case "charging-detail-full", "charging-detail-expanded": return 0
        case "charging-detail-gap": return 1
        case "charging-detail-short": return 2
        default: return nil
        }
    }
    static var opensRecordSheet: Bool { screen == "charging-record" }
    /// charging-detail-expanded: the full charge's chart opens full screen (Expand).
    static var opensExpanded: Bool { screen == "charging-detail-expanded" }

    static func prepare(_ screen: String, model: AppModel, router: Router) {
        let scooter = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                   advertisedPid: "25382", serial: "N2538000US0000001")
        model.store.put(scooter)
        try? model.keys.save(RenderSetup.demoKey, for: scooter.id)
        let profile = scooter.id.uuidString
        // Only ever the renders' temporary root (RenderSetup.makeModel), never the app's own charge recordings.
        guard model.charges.root.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path) else { return }
        let folder = model.charges.root.appendingPathComponent("charge-recordings", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var journals: [(String, Int64)] = []
        let day: Int64 = 86_400_000, start: Int64 = 1_795_000_000_000
        switch screen {
        case "charging-history-empty", "charging-learned-none": break
        case "charging-history-one": journals = [full(profile, start, from: 22, charger: "STOCK", seed: 0)]
        case "charging-learned-partial": journals = [full(profile, start, from: 55, charger: "STOCK", seed: 0)]
        default:
            journals = [full(profile, start, from: 30, charger: "STOCK", seed: 0), full(profile, start + day, from: 34, charger: "STOCK", seed: 1),
                        full(profile, start + 2 * day, from: 40, charger: "HIGH_SPEED", seed: 2),
                        short(profile, start + 3 * day), full(profile, start + 4 * day, from: 26, charger: "STOCK", seed: 3, gap: true),
                        full(profile, start + 5 * day, from: 18, charger: "STOCK", seed: 4)]
        }
        for (index, journal) in journals.enumerated() {
            let file = folder.appendingPathComponent(String(format: "00000000-0000-4000-8000-%012d.csv", index + 1))
            try? Data(journal.0.utf8).write(to: file)
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(journal.1) / 1000)], ofItemAtPath: file.path)
        }
        model.charges.open { model.charges.reloadForRenders() }
        router.path = [.battery]
    }

    /// A charge to full on a UT5 MAX's charger: a sample every 10 s, the current tapering above 85% (high-speed: 80%).
    private static func full(_ profile: String, _ wall: Int64, from: Int, charger: String, seed: Int, gap: Bool = false) -> (String, Int64) {
        let mono: Int64 = 10_000_000 + Int64(seed) * 1_000_000_000
        var text = "charge-v2,\(profile),\(charger),\(wall),\(mono)\n"
        var t: Int64 = 0
        let fast = charger == "HIGH_SPEED"
        for p in from..<100 {
            let minutes = fast ? (p < 80 ? 0.9 : 0.9 + Double(p - 80) * 0.2) : (p < 85 ? 1.6 + Double(seed) * 0.03 : 1.6 + Double(p - 85) * 0.32)
            let span = Int64((minutes * 60_000).rounded())
            var k: Int64 = 0
            while k < span {
                let amps = fast ? (p < 80 ? 6.5 : 6.5 * max(0.15, 1 - Double(p - 80) * 0.05)) : (p < 85 ? 1.98 : 1.98 * max(0.15, 1 - Double(p - 85) * 0.06))
                let volts = ((46 + Double(p) * 0.075) * 100).rounded() / 100
                let hole = gap && p == 60 && k == 0
                if !(gap && p == 60 && k > 0 && k < 120_000) {
                    text += row(wall + t, mono + t, Double(p), volts, -amps, fast ? 30 : 23, hole)
                }
                k += 10_000; t += 10_000
            }
        }
        text += row(wall + t, mono + t, 100, 53.5, -0.2, 24, false)
        text += "end,COMPLETE\n"
        return (text, wall + t)
    }

    /// A short top-up that ends when the rider unplugs.
    private static func short(_ profile: String, _ wall: Int64) -> (String, Int64) {
        let mono: Int64 = 9_000_000_000
        var text = "charge-v2,\(profile),STOCK,\(wall),\(mono)\n"
        var t: Int64 = 0
        for p in 61..<73 {
            for _ in 0..<10 { text += row(wall + t, mono + t, Double(p), 50.6 + Double(p - 61) * 0.07, -1.98, 22, false); t += 10_000 }
        }
        text += "end,CHARGING_ENDED\n"
        return (text, wall + t)
    }

    private static func row(_ wall: Int64, _ mono: Int64, _ soc: Double, _ volts: Double, _ amps: Double, _ temp: Double, _ gap: Bool) -> String {
        let power = volts * amps
        let parts: [String] = ["s", String(wall), String(mono), ChargeJava.double(soc), ChargeJava.double(volts), ChargeJava.double(amps),
                               ChargeJava.double(power), ChargeJava.double(temp), gap ? "1" : "0", "", "", "", "", "", "", "0"]
        return parts.joined(separator: ",") + "\n"
    }
}

/// Opens a page by itself when the render asks (`when`), a moment after this page shows.
struct RenderPush<Destination: View>: ViewModifier {
    let when: Bool
    @ViewBuilder let destination: () -> Destination
    @State private var open = false
    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $open, destination: destination)
            .onAppear { if when { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { open = true } } }
            .onChange(of: when) { _, now in if now { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { open = true } } }
    }
}
#endif
