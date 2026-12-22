import Foundation

/// Automatic backups to a user-chosen folder. The folder lives wherever the
/// user points it — iCloud Drive's folder included — which keeps the library
/// safe without cloud entitlements (the free development team can't provision
/// CloudKit containers; a Files-picked folder needs no entitlement at all).
///
/// A security-scoped bookmark persists the grant across launches; running a
/// backup re-opens the scope, copies a fresh export, and records the time so
/// the daily throttle can skip redundant runs.
enum AutoBackup {
    private static let enabledKey = "autoBackupEnabled"
    private static let bookmarkKey = "autoBackupFolderBookmark"
    private static let lastRunKey = "autoBackupLastRun"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    /// The backup folder, resolving the stored bookmark (nil when no folder
    /// has been chosen or the grant was revoked). Resolving does NOT grant
    /// access — callers must `startAccessingSecurityScopedResource()` on the
    /// result before writing.
    static func folderURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale)
        return stale ? nil : url
    }

    /// Remember a folder grant (called with the URL already scope-open).
    static func setFolder(_ url: URL) throws {
        let data = try url.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: "autoBackupFolderName")
    }

    static var folderName: String? {
        UserDefaults.standard.string(forKey: "autoBackupFolderName")
    }

    static func clearFolder() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: "autoBackupFolderName")
    }

    static var lastRun: Date? {
        UserDefaults.standard.object(forKey: lastRunKey) as? Date
    }

    static func markRun() {
        UserDefaults.standard.set(Date(), forKey: lastRunKey)
    }

    /// Daily throttle: run when enabled, a folder exists, and the last run
    /// is older than 24 hours (or never ran).
    static func needsRun(now: Date = Date()) -> Bool {
        guard isEnabled, folderURL() != nil else { return false }
        guard let last = lastRun else { return true }
        return now.timeIntervalSince(last) >= 24 * 3600
    }

    /// Dated backup file name for a run (the export is a JSON document).
    static func fileName(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        return "ChessAnalyzer-Backup-\(f.string(from: now)).json"
    }
}