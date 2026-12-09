// The scooter pictures this build bundles (VoltScooterArt in the built Info.plist, written by Config/scooter-art.sh):
// Android's NAVEE photos, or in the store flavour our own drawings. The charging pictures' geometry follows it
// (ScooterArt in VoltKit).

import Foundation
import VoltKit

extension ScooterArt {
    /// The set in this app's bundle, read once.
    static let bundled = ScooterArt.named(Bundle.main.object(forInfoDictionaryKey: "VoltScooterArt") as? String)
}
