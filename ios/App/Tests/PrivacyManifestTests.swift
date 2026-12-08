// Apple's privacy manifest (App/Privacy/PrivacyInfo.xcprivacy): the built app carries it, it says no tracking and no data
// collected, and its required-reason API categories are exactly the ones the app's code uses (its own sources, the Live
// Activity's shared ones and VoltKit's, which link into the app). The VoltLive extension has no manifest, so its own code
// must use none of them. The API names are Apple's list, "Describing use of required reason API" (checked Dec 8 2026).

import Foundation
import XCTest

final class PrivacyManifestTests: XCTestCase {
    /// Each category and the names in code that use it. A false hit only asks for a category to be declared.
    static let categories: [(String, [String])] = [
        ("NSPrivacyAccessedAPICategoryUserDefaults", ["UserDefaults", "@AppStorage"]),
        ("NSPrivacyAccessedAPICategoryFileTimestamp",
         ["creationDate", "modificationDate", "fileModificationDate", "contentModificationDateKey", "creationDateKey",
          "getattrlist", "fgetattrlist", "getattrlistbulk", "getattrlistat", "lstat(", "fstat(", "fstatat(", "= stat()"]),
        ("NSPrivacyAccessedAPICategorySystemBootTime", ["systemUptime", "mach_absolute_time"]),
        ("NSPrivacyAccessedAPICategoryDiskSpace",
         ["volumeAvailableCapacity", "volumeTotalCapacity", "systemFreeSize", "systemSize", "statfs", "statvfs"]),
        ("NSPrivacyAccessedAPICategoryActiveKeyboards", ["activeInputModes"]),
    ]

    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized

    /// The categories the Swift files under `folders` (relative to ios/) use, comment lines left out.
    static func used(_ folders: [String]) -> [String: [String]] {
        var hits: [String: [String]] = [:]
        for folder in folders {
            let root = ios.appendingPathComponent(folder)
            guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in walk where file.pathExtension == "swift" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                    .joined(separator: "\n")
                for (category, names) in categories where names.contains(where: { code.contains($0) }) {
                    hits[category, default: []].append(file.lastPathComponent)
                }
            }
        }
        return hits
    }

    func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"), "the app bundles its manifest")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    func testNoTrackingAndNoDataCollected() throws {
        let m = try manifest()
        XCTAssertEqual(m["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((m["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((m["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
    }

    func testTheDeclaredCategoriesAreTheOnesTheCodeUses() throws {
        let entries = try XCTUnwrap(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var declared: [String: [String]] = [:]
        for entry in entries {
            let type = try XCTUnwrap(entry["NSPrivacyAccessedAPIType"] as? String)
            let reasons = try XCTUnwrap(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
            XCTAssertFalse(reasons.isEmpty, type)
            declared[type] = reasons
        }
        XCTAssertEqual(declared["NSPrivacyAccessedAPICategoryUserDefaults"], ["CA92.1"])
        XCTAssertEqual(declared["NSPrivacyAccessedAPICategoryFileTimestamp"], ["C617.1"])
        XCTAssertEqual(declared["NSPrivacyAccessedAPICategoryDiskSpace"], ["E174.1", "7D9E.1"])
        XCTAssertEqual(declared["NSPrivacyAccessedAPICategorySystemBootTime"], ["35F9.1", "3D61.1"])
        let used = Self.used(["App/Sources", "App/Live/Shared", "VoltKit/Sources"])
        XCTAssertFalse(used.isEmpty, "the sources were found at \(Self.ios.path)")
        for (category, files) in used {
            XCTAssertNotNil(declared[category], "\(category) is used (\(files.sorted().prefix(5))) but not declared")
        }
        for category in declared.keys {
            XCTAssertNotNil(used[category], "\(category) is declared but no code uses it")
        }
    }

    func testTheExtensionUsesNone() {
        let used = Self.used(["App/Live/Extension", "App/Live/Shared"])
        XCTAssertTrue(used.isEmpty, "VoltLive has no privacy manifest; give it one in project.yml for \(used)")
    }
}
