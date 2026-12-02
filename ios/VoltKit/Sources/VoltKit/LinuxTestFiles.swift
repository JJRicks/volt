// Linux only, for the tests in CI (ios/README.md, "Linux"). Apple platforms never compile this file's contents: the
// iPhone and Mac keep FileManager.replaceItemAt and the Objective-C runtime's autoreleasepool.
#if !canImport(Darwin)
import Foundation

enum LinuxTestFiles {
    /// FileManager.replaceItemAt's job for a temporary file beside its target. swift-corelibs-foundation 6.1's
    /// replaceItemAt deletes the original and then throws "The file doesn't exist" on Linux, so a same-directory
    /// rename(2), which replaces the target atomically, stands in. False when it fails.
    static func replace(_ file: URL, with temporary: URL) -> Bool { rename(temporary.path, file.path) == 0 }
}
#endif

#if !canImport(ObjectiveC)
/// Linux has no autorelease pools (no Objective-C runtime), so RideJournal's pools just run their body.
func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
