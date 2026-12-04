// The rides list's extras (RidesScreen): the saved rides' size beside the count (measureStorage) and All rides' route
// thumbnails (loadThumbnails), each read on one low-priority queue of their own, off the main thread, so the list
// never waits for them.

import Foundation
import VoltKit

extension RideController {
    /// RidesScreen.thumbLoader: one background queue, lowest priority, for the thumbnails and the size.
    static let listQueue = DispatchQueue(label: "com.jjricks.volt.rides.thumbnails", qos: .background)

    /// RidesScreen.THUMBS: outlines by ride id, journal length and time, the 96 used last (the process's, as Android's
    /// static map).
    final class ThumbnailCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: [Float]] = [:]
        private var order: [String] = []
        func get(_ key: String) -> [Float]? {
            lock.lock(); defer { lock.unlock() }
            guard let value = entries[key] else { return nil }
            order.removeAll { $0 == key }; order.append(key)
            return value
        }
        func put(_ key: String, _ value: [Float]) {
            lock.lock(); defer { lock.unlock() }
            entries[key] = value
            order.removeAll { $0 == key }; order.append(key)
            while order.count > RouteThumbnail.cacheSize { entries.removeValue(forKey: order.removeFirst()) }
        }
        var count: Int { lock.lock(); defer { lock.unlock() }; return entries.count }
    }
    static let thumbnailCache = ThumbnailCache()

    /// RidesScreen.measureStorage: the rides and phone-rides folders added up off the main thread, then the count line.
    func measureStorage() {
        let folders = [root.appendingPathComponent("rides", isDirectory: true), phoneDirectory]
        RideController.listQueue.async { [weak self] in
            let bytes = folders.reduce(Int64(0)) { $0 + RouteThumbnail.bytes($1) }
            DispatchQueue.main.async { self?.storedBytes = bytes }
        }
    }

    /// RidesScreen.loadThumbnails: each shown ride's outline, from the cache when its journal hasn't changed, else read
    /// off the main thread and published when it arrives.
    func loadThumbnails(_ ids: [String]) {
        for id in ids {
            // PhoneRideStore.rawCsv's rule: an id that isn't a ride's has no thumbnail.
            guard PhoneRideJournal.valid(id) else { continue }
            let file = phoneDirectory.appendingPathComponent(id + "-phone.csv")
            let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
            let length = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attributes?[.modificationDate] as? Date).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
            let key = id + ":" + String(length) + ":" + String(modified)
            if let cached = RideController.thumbnailCache.get(key) {
                if thumbnails[id] != cached { thumbnails[id] = cached }
                continue
            }
            RideController.listQueue.async { [weak self] in
                let route = RouteThumbnail.read(file)
                RideController.thumbnailCache.put(key, route)
                DispatchQueue.main.async { self?.thumbnails[id] = route }
            }
        }
    }
}
