// DEBUG builds only: the parked hardware sweep's launch hook and its plain progress screen (VoltKit's HardwareSweep
// does the work). Launch arguments:
//
//   -VoltHardwareSweep list        print the plan (what would change, to what, what's skipped and why); reads only
//   -VoltHardwareSweep run         change, read back and restore every control on HardwareSweep.include
//   -VoltSweepLock                 with run: also lock/unlock (parked, not charging, fresh lock state only)
//   -VoltSweepScooter <name>       which saved scooter, when more than one is saved
//   -VoltSweepSimulation           against the app's simulated scooter instead (no Bluetooth)
//
// It connects to the saved scooter the normal way (AppModel.connect: the same matcher, the same Keychain key), waits
// until the session is ready, runs, and writes Documents/hardware-sweep-<UTC time>.json and .txt (no owner key, no
// hardware address, only the serial's last 4 characters). The tool's own words are English only: a developer tool,
// never shown to riders. In a Release build the hook below returns the view unchanged and nothing else here exists.

import SwiftUI
import VoltKit

extension View {
    /// The one call site (VoltApp): a no-op unless a DEBUG build was launched with -VoltHardwareSweep.
    func hardwareSweepHook(_ model: AppModel) -> some View {
        #if DEBUG
        modifier(HardwareSweepHook(model: model))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct HardwareSweepHook: ViewModifier {
    let model: AppModel
    private let options = HardwareSweep.Options.parse(ProcessInfo.processInfo.arguments)

    func body(content: Content) -> some View {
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

    // HardwareSweepHost: the connection's session (a new one after a reconnect), on the session's clock and queue.
    var sweepSession: Session? { connection?.session }
    var sweepNowMs: Int64 { SessionClock.continuousMs() }
    func sweepAfter(_ delayMs: Int64, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(max(0, delayMs))), execute: work)
    }

    func start() {
        guard !started else { return }
        started = true
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-VoltSweepSimulation") {
            connection = model.startSimulation()
            line("Using the simulated scooter")
        } else {
            let saved = model.store.scooters
            var pick: SavedScooter?
            if let at = arguments.firstIndex(of: "-VoltSweepScooter"), at + 1 < arguments.count {
                pick = saved.first { $0.name == arguments[at + 1] }
            } else if saved.count == 1 {
                pick = saved[0]
            }
            guard let pick else {
                trouble = saved.isEmpty ? "No saved scooter. Add one first." : "Several saved scooters: name one with -VoltSweepScooter <name>."
                verdict = "Nothing was run."
                return
            }
            connection = model.connect(pick.id)
            line("Connecting to \(model.displayName(pick))")
        }
        let info = Bundle.main.infoDictionary
        let build = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")) DEBUG"
        let runner = HardwareSweepRunner(host: self, options: options, appBuild: build)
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
            line("Report: Documents/\(base).json and .txt")
        } catch {
            line("Couldn't write the report: \(error.localizedDescription)")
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
                        Section { Text(controller.trouble).foregroundStyle(.red).font(.headline) }
                    }
                    if !controller.verdict.isEmpty {
                        Section("Verdict") {
                            Text(controller.verdict).font(.headline)
                            ForEach(controller.files, id: \.self) { Text("Documents/" + $0).font(.footnote.monospaced()) }
                        }
                    }
                    Section(options.mode == .list ? "Plan (reads only)" : "Progress") {
                        ForEach(Array(controller.lines.enumerated()), id: \.offset) { item in
                            Text(item.element).font(.footnote.monospaced()).id(item.offset)
                        }
                    }
                }
                .onChange(of: controller.lines.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }
            .navigationTitle(options.mode == .list ? "Hardware sweep: list" : "Hardware sweep")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { controller.start() }
    }
}
#endif
