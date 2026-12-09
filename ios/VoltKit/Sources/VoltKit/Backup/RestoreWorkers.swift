// Restore work spread over a few threads (RestoreWorkers.java, 2.0.9): the files a restore unpacks are flushed to storage
// while the next ones are written, staged rides are checked or matched to their scooters side by side, and the safety
// copy's files are copied side by side. `await` returns only when every task has finished, so a caller's guarantee
// ("every staged file is on storage before the stage is ready") holds as before; the first failure is thrown once none
// is still running, so nothing still runs on a folder being removed.
import Foundation

final class RestoreWorkers: @unchecked Sendable {
    /// Threads for one restore's work: enough for the phone's storage queue and cores, few enough to leave the screen
    /// smooth (Android's rule: the cores less one, at most 4).
    static func threads() -> Int { max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 1)) }

    private let queue = DispatchQueue(label: "volt.restore.workers", qos: .userInitiated, attributes: .concurrent)
    private let group = DispatchGroup()
    private let slots: DispatchSemaphore
    private let lock = NSLock()
    private var failure: Error?
    private var stopped = false

    init(threads: Int = RestoreWorkers.threads()) { slots = DispatchSemaphore(value: max(1, threads)) }

    /// Runs `body` with a set of workers and waits for every task it started before returning or throwing: on a failure
    /// in `body`, tasks not started yet never start and running ones finish first.
    static func with<T>(_ body: (RestoreWorkers) throws -> T) throws -> T {
        let workers = RestoreWorkers()
        do {
            let result = try body(workers)
            try workers.await()
            return result
        } catch { workers.close(); throw error }
    }

    /// Runs a task beside the caller's work; the caller waits here while every thread is busy. After a failure, tasks
    /// not started yet are skipped.
    func run(_ task: @escaping () throws -> Void) {
        slots.wait()
        group.enter()
        queue.async { [self] in
            defer { slots.signal(); group.leave() }
            if isStopped { return }
            do { try task() } catch { fail(error) }
        }
    }

    /// Flushes this closed file's bytes to storage, beside the caller's work.
    func sync(_ url: URL) { run { try Durable.syncFile(url) } }

    /// Waits for every task; throws the first failure once none is still running.
    func await() throws {
        group.wait()
        lock.lock(); let first = failure; lock.unlock()
        if let first { throw first }
    }

    /// Stops taking work and waits for what is running (after a failure: before its folder is removed).
    func close() {
        lock.lock(); stopped = true; lock.unlock()
        group.wait()
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped || failure != nil }
    private func fail(_ error: Error) {
        lock.lock()
        if failure == nil { failure = error }
        lock.unlock()
    }
}
