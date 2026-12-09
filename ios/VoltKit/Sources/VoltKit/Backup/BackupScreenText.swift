// What the Back up & restore page shows beside each category (BackupActivity.backupCategories and restoreCategories),
// and the category names (BackupRegistry.labelMsg). Android writes the counts in English (BackupArchive.plural, its l10n
// baseline); the iPhone words them from the catalog (count(_:_:)).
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
        case "rides": return Self.count("rides", count)
        case "charges": return Self.count("charges", count)
        case "preferences": return Self.count("settings", count)
        default: return Self.count("scooters", count)
        }
    }

    /// "3 rides", "1 scooter": Android's rides_history_count and menu_settings_count where they say the same, else the
    /// iPhone's ios_backup_count_charges and _scooters (Android's readings_value_charges counts the scooter's charge cycles).
    static func count(_ noun: String, _ count: Int) -> String {
        switch noun {
        case "rides": return TextCatalog.plural("rides_history_count", count, count)
        case "settings": return TextCatalog.plural("menu_settings_count", count, count)
        case "charges": return TextCatalog.plural("ios_backup_count_charges", count, count)
        default: return TextCatalog.plural("ios_backup_count_scooters", count, count)
        }
    }

    /// backupCategories: what a category holds on this phone ({items, bytes} from BackupArchive.inventory). `size` formats
    /// bytes as the phone shows a file size (Android: Formatter.formatShortFileSize).
    public static func backupDetail(_ category: String, items: Int64, bytes: Int64, size: (Int64) -> String) -> String {
        if items <= 0 && bytes <= 0 { return TextCatalog.string("backup_detail_none") }
        switch category {
        case "scooters": return TextCatalog.string("backup_detail_private", items)
        case "dashboards", "scooter-preferences": return Self.count("scooters", Int(items))
        case "preferences": return ""
        case "history": return size(bytes)
        default: return "\(items) · " + size(bytes)
        }
    }
    public static func hasItems(_ counts: [Int64]) -> Bool { counts[0] > 0 || counts[1] > 0 }

    /// The scooters a reviewed restore puts on this phone that it can't connect to yet: no Bluetooth address (the iPhone
    /// finds a scooter by the address it advertises; Find it nearby isn't on the iPhone yet). Each name once, in the
    /// backup's order. (A shared user's profile, role 1, connects as Android's does: it checks in with role 1.)
    public static func cantConnectYet(_ plan: BackupPlan) -> [String] {
        var noAddress: [String] = []
        for p in plan.prepared.profiles {
            let added = plan.replace || plan.mapping[p.id] == p.id
            guard added else { continue }
            if HardwareAddress(text: p.mac) == nil { noAddress.append(p.name) }
        }
        return noAddress
    }
}
