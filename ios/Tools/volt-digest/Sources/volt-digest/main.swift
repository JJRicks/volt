// volt-digest: the replay kit's Swift side (tools/ios/replay-compare.sh). For each file in a folder of Android files,
// one JSON line: its name, its size, whether VoltKit could read it, and ReplayDigest's fields, the same lines
// tests/RealDataDigest.java writes from Volt's Java. Files are read one at a time. Each file's time and the process's
// memory go to standard error (names and numbers only, never contents).
//
// Usage: volt-digest charges <folder> <out.jsonl>
//        volt-digest rides <folder> <out.jsonl>     (ride journals, read one record at a time)
//        volt-digest backup <folder> <out.jsonl>    (backup files: .voltbackup, .voltrides, layout and owner files;
//                                                    the password from VOLT_PW only, never an argument)
//        volt-digest rewrite <in> <out>             (the kit's own check: stage a synthetic backup and write it again
//                                                    with VoltKit's writer, so Java can read what the iPhone writes)
//        volt-digest stores <in> <out>              (the same through the iPhone's own stores: restore the backup onto
//                                                    a fresh phone, then write a backup from its stores)
//
// The output must be a new file outside the input folder: it is checked before anything is created.
//
// VOLT_DIGEST_SUMMARIES=<folder> (rides only): read the rides through RideLibrary with that saved-summaries folder
// (ReplayDigest.SavedRides; the journals it reads are copies in the work folder), wait for its writes before exiting,
// and print one more line on standard error: rides served from saved entries, replays, entries written, and the
// library's time. The JSON lines keep their shape.
import Foundation
import VoltKit

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// The process's peak resident memory so far, in bytes (macOS reports ru_maxrss in bytes, Linux in kilobytes).
func peakBytes() -> Int64 {
    var usage = rusage()
    #if canImport(Darwin)
    getrusage(RUSAGE_SELF, &usage)
    return Int64(usage.ru_maxrss)
    #else
    // Linux CI: ru_maxrss is in kilobytes there.
    getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage)
    let kilobytes = Int64(usage.ru_maxrss)
    return kilobytes * 1024
    #endif
}

#if !canImport(ObjectiveC)
/// Linux CI: no Objective-C runtime, so no autorelease pools; the body just runs.
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif

/// The process's current physical footprint, in bytes.
func footprintBytes() -> Int64 {
    #if !canImport(Darwin)
    return -1   // Linux CI: no Mach task info (standard error's diagnostics only)
    #else
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Int64(info.phys_footprint) : -1
    #endif
}

let args = CommandLine.arguments
if args.count == 4 && ["rewrite", "stores"].contains(args[1]) { rewrite(URL(fileURLWithPath: args[2]), URL(fileURLWithPath: args[3]), stores: args[1] == "stores"); exit(0) }
guard args.count == 4, ["charges", "rides", "backup"].contains(args[1]) else { fail("usage: volt-digest charges|rides|backup <folder> <out.jsonl>", 2) }
let kind = args[1], folder = URL(fileURLWithPath: args[2]), output = URL(fileURLWithPath: args[3])
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { fail("Not a folder: \(folder.path)", 2) }
let work = URL(fileURLWithPath: output.path + ".swift-work")
// Every path is checked before anything is created: the output must be new and outside the input folder (a hand-typed
// call naming an input file must never empty it), and the work folder, removed recursively, must be new and apart from it.
if let problem = DigestPaths.problem(folder: folder, output: output, work: work) { fail(problem, 2) }
let summaries = ProcessInfo.processInfo.environment["VOLT_DIGEST_SUMMARIES"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
if summaries != nil && kind != "rides" { fail("VOLT_DIGEST_SUMMARIES applies to rides only", 2) }
if let summaries {
    let s = summaries.standardizedFileURL.resolvingSymlinksInPath().path + "/", f = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
    if s.hasPrefix(f) || f.hasPrefix(s) { fail("The summaries folder overlaps the input folder: \(summaries.path)", 2) }
    // Its prune would otherwise see the output and the work folder's copies as strays.
    let o = output.standardizedFileURL.resolvingSymlinksInPath().path
    let w = work.standardizedFileURL.resolvingSymlinksInPath().path + "/"
    if o.hasPrefix(s) || w.hasPrefix(s) || s.hasPrefix(w) {
        fail("The summaries folder holds the output or the work folder: \(summaries.path)", 2)
    }
}
guard FileManager.default.createFile(atPath: output.path, contents: nil), let out = try? FileHandle(forWritingTo: output) else {
    fail("Cannot write \(output.path)", 2)
}
let saved: ReplayDigest.SavedRides?
do { saved = try summaries.map { try ReplayDigest.SavedRides(folder: folder, work: work, summaries: $0) } }
catch { try? FileManager.default.removeItem(at: work); fail("Cannot prepare the saved-summaries read", 2) }
let mb = { (bytes: Int64) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
var total = 0.0
for name in ReplayDigest.sortedNames(folder) {
    let file = folder.appendingPathComponent(name)
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path), attributes[.type] as? FileAttributeType == .typeRegular else { continue }
    let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
    let started = DispatchTime.now().uptimeNanoseconds
    let line: String = autoreleasepool {
        do {
            let result = kind == "rides" ? try (saved?.ride(file: file) ?? ReplayDigest.ride(file: file))
                : kind == "backup" ? try ReplayDigest.backup(file: file, work: work, password: ProcessInfo.processInfo.environment["VOLT_PW"])
                : try ReplayDigest.charge(file: file, work: work)
            return ReplayDigest.line(name: name, size: size, readable: result.readable, fields: result.fields)
        } catch {
            // An exception is never a verdict: the compare reports it as an error, never as a match.
            return ReplayDigest.line(name: name, size: size, readable: false, fields: [("error", "exception")])
        }
    }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
    total += ms
    out.write(Data((line + "\n").utf8))
    FileHandle.standardError.write(Data("volt-digest \(name): \(String(format: "%.1f", ms)) ms, \(mb(size)) file, footprint \(mb(footprintBytes())), peak \(mb(peakBytes()))\n".utf8))
}
try? out.close()
if let saved {
    saved.finish()
    FileHandle.standardError.write(Data("volt-digest summaries: served \(saved.served), replays \(saved.replays), written \(saved.written), library \(String(format: "%.0f", saved.libraryMs)) ms\n".utf8))
}
try? FileManager.default.removeItem(at: work)
FileHandle.standardError.write(Data("volt-digest: \(String(format: "%.0f", total)) ms in all, peak \(mb(peakBytes()))\n".utf8))

/// `rewrite`: a synthetic backup staged, then written again by VoltKit (a category backup with the categories it holds,
/// or a .voltrides file), so the kit's check can hand the iPhone's output to Volt's Java.
/// `stores`: the same, restored into the iPhone's own stores and written from them (BackupRewrite.throughStores).
func rewrite(_ input: URL, _ output: URL, stores: Bool) {
    guard !FileManager.default.fileExists(atPath: output.path) else { fail("The output exists: \(output.path)", 2) }
    let root = URL(fileURLWithPath: output.path + ".swift-work")
    guard !FileManager.default.fileExists(atPath: root.path) else { fail("The work folder exists: \(root.path)", 2) }
    defer { try? FileManager.default.removeItem(at: root) }
    let password = ProcessInfo.processInfo.environment["VOLT_PW"]
    do { if stores { try BackupRewrite.throughStores(input, to: output, work: root, password: password) } else { try BackupRewrite.rewrite(input, to: output, work: root, password: password) } }
    catch { fail("rewrite failed: \(error)", 1) }
}
