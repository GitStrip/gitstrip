import Foundation

/// How long GitStrip keeps evidence records and held originals. Police forces, banks and employers
/// can take weeks to ask for evidence, so the default is 90 days; the person can choose 30 to 365,
/// and can keep any single record until they delete it themselves ("pinned").
public enum Retention {
    public static let choices = [30, 90, 180, 365]
    public static let defaultDays = 90
    /// A warning goes out this long before a record (and its held original) is deleted.
    public static let warnBefore: TimeInterval = 3 * 24 * 60 * 60

    /// Shared by the app and the command-line tool, so both purge on the same schedule.
    static let defaults = UserDefaults(suiteName: "com.district5.gitstrip.shared") ?? .standard
    private static let key = "retentionDays"

    public static var days: Int {
        get {
            if let override = ProcessInfo.processInfo.environment["GITSTRIP_RETENTION_DAYS"], let d = Int(override), d > 0 { return d }
            let stored = defaults.integer(forKey: key)
            return stored > 0 ? stored : defaultDays
        }
        set { defaults.set(max(1, newValue), forKey: key) }
    }

    public static var interval: TimeInterval { TimeInterval(days) * 24 * 60 * 60 }

    public static func label(_ days: Int) -> String {
        switch days {
        case 365: return loc("1 year")
        case let d where d % 30 == 0: return loc("\(d / 30) months")
        default: return loc("\(days) days")
        }
    }
}
