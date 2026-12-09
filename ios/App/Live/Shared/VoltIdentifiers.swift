import Foundation

/// The identifiers set once in Config/Volt.xcconfig (ios/RELEASE-IDENTIFIERS.md), read back from the built Info.plist,
/// so no Swift source spells them (ReleaseIdentifiersTests). Shared by the app and its widget extension; each bundle's
/// Info.plist carries the keys it needs.
enum VoltIdentifiers {
    /// A string from this bundle's Info.plist, or "" when it has none.
    static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
    /// Volt's own link scheme (VOLT_URL_SCHEME; the app declares it in CFBundleURLTypes).
    static let urlScheme = info("VoltURLScheme")
    /// The Lock bar widget's link to Home's lock bar. Nil without a scheme, when the widget's tap just opens the app.
    static let homeLockURL: URL? = urlScheme.isEmpty ? nil : URL(string: urlScheme + "://home/lock")
}
