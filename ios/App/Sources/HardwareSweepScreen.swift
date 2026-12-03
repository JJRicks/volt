// DEBUG builds only: the parked hardware sweep's launch hook and its plain progress screen (VoltKit's HardwareSweep
// does the work). Launch arguments:
//
//   -VoltHardwareSweep list        print the plan (what would change, to what, what's skipped and why); reads only
//   -VoltHardwareSweep run         change, read back and restore every control on HardwareSweep.include
//   -VoltSweepLock                 with run: also lock/unlock (parked, not charging, fresh lock state only)
//   -VoltSweepScooter <name>       which saved scooter, by the name the scooter list shows (its typed name, else its
//                                  model name); needed when more than one is saved, and it must match exactly one
//   -VoltSweepSimulation           against the app's simulated scooter instead (no Bluetooth)
//   -VoltSweepAcknowledgeUnfinished  run even though an earlier sweep left a step unfinished (after checking it)
//
// Before each change the scooter (its id, shown name and serial's last 4), the control and its original value are
// written to Documents/hardware-sweep-unfinished.json (one entry per scooter), and removed once its restore is confirmed.
// If the app dies in between, the next launch (list or run) shows that step first, and a run on that scooter refuses
// until it is acknowledged with -VoltSweepAcknowledgeUnfinished, which clears only that scooter's entry. Another
// scooter's entry is shown and blocks nothing.
//
// It connects to the saved scooter the normal way (AppModel.connect: the same matcher, the same Keychain key), waits
// until the session is ready, runs, and writes Documents/hardware-sweep-<UTC time>.json and .txt (no owner key, no
// hardware address, only the serial's last 4 characters). The tool's own words are English only: a developer tool,
// never shown to riders. None of it, nor its call site, is in a Release build.

#if DEBUG
import SwiftUI
import VoltKit

extension View {
    /// The one call site (VoltApp, itself inside #if DEBUG): does nothing unless launched with -VoltHardwareSweep.
    func hardwareSweepHook(_ model: AppModel) -> some View { modifier(HardwareSweepHook(model: model)) }
}

private struct HardwareSweepHook: ViewModifier {
    let model: AppModel
    private let options = HardwareSweep.Options.parse(ProcessInfo.processInfo.arguments)

    func body(content: Content) -> some View {
        // The wake log hangs off this hook too (WakeLogHook: nothing unless launched with -VoltWake…).
        sweep(content).onAppear { WakeLogHook.install(model) }
    }

    @ViewBuilder private func sweep(_ content: Content) -> some View {
        if let options {
            content.fullScreenCover(isPresented: .constant(true)) { HardwareSweepView(model: model, options: options) }
        } else {
            content
        }
    }
}

/// Runs one sweep on the app's connection and keeps its progress for the screen.
final class HardwareSweepController: ObservableObject, HardwareSweepHost {
    @Published private(set) var lines: [String] = []
    @Published private(set) var verdict = ""
    @Published private(set) var trouble = ""
    @Published private(set) var files: [String] = []
    private let model: AppModel
    private let options: HardwareSweep.Options
    private var connection: ScooterConnection?
    private var runner: HardwareSweepRunner?
    private var started = false

    init(model: AppModel, options: HardwareSweep.Options) {
        self.model = model
        self.options = options
    }

    // HardwareSweepHost: the connection's session (a new one after a reconnect), on the session's clock and queue. Only
    // while that connection is still the app's: one the app replaced or closed has no session for the sweep.
    var sweepSession: Session? {
        guard let connection, model.connection === connection else { return nil }
        return connection.session
    }

    /// Which saved scooter the sweep uses: by the name the scooter list shows (its typed name, else its model name),
    /// exactly one match; with no name, the only saved scooter. Otherwise the reason, with the choices.
    static func pick(_ arguments: [String], saved: [SavedScooter], shown: (SavedScooter) -> String) -> Result<SavedScooter, PickRefusal> {
        let choices = TextCatalog.string("ios_sweep_saved_choices", saved.map { "\"\(shown($0))\"" }.joined(separator: ", "))
        if let at = arguments.firstIndex(of: "-VoltSweepScooter"), at + 1 < arguments.count {
            let wanted = arguments[at + 1]
            let matches = saved.filter { shown($0) == wanted }
            if matches.count == 1 { return .success(matches[0]) }
            return .failure(PickRefusal(words: (matches.isEmpty ? TextCatalog.string("ios_sweep_pick_none", wanted)
                                                : TextCatalog.string("ios_sweep_pick_several_named", wanted)) + " " + choices))
        }
        if saved.count == 1 { return .success(saved[0]) }
        return .failure(PickRefusal(words: saved.isEmpty ? TextCatalog.string("ios_sweep_pick_empty")
                                    : TextCatalog.string("ios_sweep_pick_several") + " " + choices))
    }

    struct PickRefusal: Error, Equatable { let words: String }
    var sweepNowMs: Int64 { SessionClock.continuousMs() }
    func sweepAfter(_ delayMs: Int64, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(max(0, delayMs))), execute: work)
    }

    func start(arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard !started else { return }
        started = true
        let scooter: HardwareSweep.ScooterRef
        if arguments.contains("-VoltSweepSimulation") {
            scooter = HardwareSweep.ScooterRef(id: "simulation", name: TextCatalog.string("ios_sweep_simulated_scooter"))
            connection = model.startSimulation()
            line(TextCatalog.string("ios_sweep_using_simulation"))
        } else {
            switch Self.pick(arguments, saved: model.store.scooters, shown: { self.model.displayName($0) }) {
            case .failure(let refusal):
                trouble = refusal.words
                verdict = TextCatalog.string("ios_sweep_nothing_run")
                line(trouble)
                return
            case .success(let pick):
                // The serial's last 4 and the address tag too, so an earlier trail still matches after a forget and re-add.
                scooter = HardwareSweep.ScooterRef(id: pick.id.uuidString, name: model.displayName(pick),
                                                   serialLast4: String((pick.serial ?? "").suffix(4)),
                                                   addressTag: pick.address.map { HardwareSweep.addressTag($0, salt: HardwareSweep.addressSalt(model.settings)) } ?? "",
                                                   legacyAddressTag: pick.address.map { HardwareSweep.addressTag($0, salt: []) } ?? "")
                connection = model.connect(pick.id)
                line(TextCatalog.string("ios_sweep_connecting", model.displayName(pick)))
            }
        }
        let info = Bundle.main.infoDictionary
        let build = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")) DEBUG"
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            trouble = TextCatalog.string("ios_sweep_no_documents")
            verdict = TextCatalog.string("ios_sweep_nothing_run")
            return
        }
        // The simulated scooter keeps its own trail, so a simulation run never shows or clears a real scooter's.
        let simulated = arguments.contains("-VoltSweepSimulation")
        let trail = FileHardwareSweepTrail(url: documents.appendingPathComponent(simulated ? "hardware-sweep-unfinished-simulation.json"
                                                                                           : "hardware-sweep-unfinished.json"))
        let runner = HardwareSweepRunner(host: self, options: options, trail: trail, scooter: scooter, appBuild: build)
        runner.onProgress = { [weak self] text in self?.line(text) }
        runner.onFinished = { [weak self] report in self?.finished(report) }
        self.runner = runner
        UIApplication.shared.isIdleTimerDisabled = true
        runner.start()
    }

    private func line(_ text: String) { lines.append(text) }

    private func finished(_ report: HardwareSweep.Report) {
        UIApplication.shared.isIdleTimerDisabled = false
        verdict = report.verdict
        trouble = report.trouble
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let base = "hardware-sweep-" + stamp.string(from: Date())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(report).write(to: documents.appendingPathComponent(base + ".json"), options: .atomic)
            try Data(HardwareSweep.text(report).utf8).write(to: documents.appendingPathComponent(base + ".txt"), options: .atomic)
            files = [base + ".json", base + ".txt"]
            line(TextCatalog.string("ios_sweep_report_files", base))
        } catch {
            line(TextCatalog.string("ios_sweep_report_failed", error.localizedDescription))
        }
    }
}

struct HardwareSweepView: View {
    @StateObject private var controller: HardwareSweepController
    @Environment(\.dismiss) private var dismiss
    private let options: HardwareSweep.Options

    init(model: AppModel, options: HardwareSweep.Options) {
        self.options = options
        _controller = StateObject(wrappedValue: HardwareSweepController(model: model, options: options))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if !controller.trouble.isEmpty {
                        Section { Text(controller.trouble).foregroundStyle(.red).font(VoltType.cardHeading.font) }
                    }
                    if !controller.verdict.isEmpty {
                        Section(TextCatalog.string("ios_sweep_verdict")) {
                            Text(controller.verdict).font(VoltType.cardHeading.font)
                            ForEach(controller.files, id: \.self) { Text("Documents/" + $0).font(VoltType.caption.font) }
                        }
                    }
                    Section(options.mode == .list ? TextCatalog.string("ios_sweep_plan") : TextCatalog.string("ios_sweep_progress")) {
                        ForEach(Array(controller.lines.enumerated()), id: \.offset) { item in
                            Text(item.element).font(VoltType.rowValue.font).id(item.offset)
                        }
                    }
                }
                .onChange(of: controller.lines.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
            .navigationTitle(options.mode == .list ? TextCatalog.string("ios_sweep_title_list") : TextCatalog.string("ios_sweep_title"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { controller.start() }
    }
}
#endif
