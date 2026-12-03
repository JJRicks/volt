// The scooter's photo in Home's battery card (DashboardScreen's OverviewCard picture, ScooterPhotos): Android's bundled
// model photos (res/drawable-nodpi, shared into the app), picked by ModelRegistry.photo. A model without one has none,
// and the card lays out without it.

import SwiftUI
import UIKit
import VoltKit

enum ParkedPhoto {
    private static let cache = NSCache<NSString, UIImage>()

    /// The photo for a scooter, decoded once per file.
    static func image(for d: DeviceDescriptor?) -> UIImage? {
        guard let file = ScooterPhotoFiles.file(for: d) else { return nil }
        if let cached = cache.object(forKey: file as NSString) { return cached }
        guard let path = Bundle.main.path(forResource: file, ofType: "webp"), let image = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: file as NSString)
        return image
    }

    /// ScooterPhotos.show's description: "NAVEE UT5 MAX scooter", or "NAVEE scooter" without a model name.
    static func label(for d: DeviceDescriptor?) -> String {
        let name = ModelRegistry.modelName(d)
        return name.isEmpty ? TextCatalog.string("ui_photo_scooter") : TextCatalog.string("ui_photo_model", name)
    }
}
