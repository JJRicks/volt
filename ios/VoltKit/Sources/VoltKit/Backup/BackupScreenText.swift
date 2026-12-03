// What the Back up & restore page shows beside each category (BackupActivity.backupCategories and restoreCategories),
// and the category names (BackupRegistry.labelMsg). Counts are English in every language, as BackupArchive.plural.
import Foundation

public enum BackupScreenText {
    /// The category's name (BackupRegistry.labelMsg), in the shown language.
    public static func label(_ category: String) -> String {
        guard let c = PrefCategory(rawValue: category) else { return category }
        switch c {
        case .scooters: return TextCatalog.string("backup_engine_category_scooters")
        case .dashboards: return TextCatalog.string("backup_engine_category_dashboards")
        case .preferences: return TextCatalog.string("backup_engine_category_preferences")
        case .rides: return TextCatalog.string("backup_engine_category_rides")
        case .charges: return TextCatalog.string("backup_engine_category_charges")
        case .history: return TextCatalog.string("backup_engine_category_history")
        case .scooterPreferences: return TextCatalog.string("backup_engine_category_scooter_preferences")
        }
    }

    /// restoreCategories: the count a backup holds for a category.
    public static func restoreDetail(_ category: String, _ count: Int) -> String {
        if count == 0 { return TextCatalog.string("backup_detail_none") }
        switch category {
        case "rides": return BackupArchive.plural(count, "ride")
        case "charges": return BackupArchive.plural(count, "charge")
        case "preferences": return BackupArchive.plural(count, "setting")
        default: return BackupArchive.plural(count, "scooter")
        }
    }

    /// backupCategories: what a category holds on this phone ({items, bytes} from BackupArchive.inventory). `size` formats
    /// bytes as the phone shows a file size (Android: Formatter.formatShortFileSize).
    public static func backupDetail(_ category: String, items: Int64, bytes: Int64, size: (Int64) -> String) -> String {
        if items <= 0 && bytes <= 0 { return TextCatalog.string("backup_detail_none") }
        switch category {
        case "scooters": return TextCatalog.string("backup_detail_private", items)
        case "dashboards", "scooter-preferences": return BackupArchive.plural(Int(items), "scooter")
        case "preferences": return ""
        case "history": return size(bytes)
        default: return "\(items) · " + size(bytes)
        }
    }
    public static func hasItems(_ counts: [Int64]) -> Bool { counts[0] > 0 || counts[1] > 0 }

    /// The scooters a reviewed restore puts on this phone that it can't connect to yet: no Bluetooth address (the iPhone
    /// finds a scooter by the address it advertises; Find it nearby isn't on the iPhone yet), or a shared user's profile
    /// (role 1: the iPhone connects only as the owner so far). Each name once, in the backup's order.
    public static func cantConnectYet(_ plan: BackupPlan) -> (noAddress: [String], sharedUser: [String]) {
        var noAddress: [String] = [], shared: [String] = []
        for p in plan.prepared.profiles {
            let added = plan.replace || plan.mapping[p.id] == p.id
            guard added else { continue }
            if HardwareAddress(text: p.mac) == nil { noAddress.append(p.name) }
            if p.role == 1 { shared.append(p.name) }
        }
        return (noAddress, shared)
    }
}

/// Layout files until DashboardLayout's checks (DashboardConfig.parseTransfer, validateTransferWidgets, readWidgets) are
/// ported: refused with Android's words for a layout it won't take, so nothing unchecked replaces a saved dashboard.
/// (Layouts inside a backup's settings travel as Android wrote them.)
public struct RefusingLayoutReader: DashboardLayoutReader {
    public init() {}
    public func layout(_ json: String) throws -> [String?]? { throw BackupError("backup_engine_not_dashboard_layout_file") }
}
