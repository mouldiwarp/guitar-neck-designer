import Foundation

/// Who this build is. Neck Modeller (2.0) grew out of Fretboard Modeller (1.x) and keeps its own Application Support
/// folder; the first time it runs it copies the Fretboard Modeller defaults across, leaving the originals as they
/// were, so 1.x can still be used alongside it.
enum AppIdentity {
    static let name = "Neck Modeller"
    /// Folder under ~/Library/Application Support.
    static let supportFolder = "Neck Modeller"
    /// Fretboard Modeller 1.x's folder: its defaults are the starting point the first time.
    static let previousSupportFolder = "Fretboard Modeller"
    /// Fretboard Modeller 1.x's preferences (read once, for the SwarfGRBL address and recent files).
    static let previousPreferences = "local.fretboard.modeller"
    static let defaults = UserDefaults.standard
    /// Shown in G-code and STL headers, and to SwarfGRBL as where files came from.
    static let header = "Neck Modeller"

    /// Copies Fretboard Modeller 1.x's defaults and preferences the first time. Never changes the 1.x files.
    static func migrateFromFretboardModeller() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let new = base.appendingPathComponent(supportFolder + "/defaults.json")
        let old = base.appendingPathComponent(previousSupportFolder + "/defaults.json")
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: old, to: new)
        }
        let migrated = "migratedFromFretboardModeller"
        guard !defaults.bool(forKey: migrated) else { return }
        defaults.set(true, forKey: migrated)
        guard let prev = UserDefaults(suiteName: previousPreferences) else { return }
        for key in ["recentProjectPaths", GCodeHub.urlKey] where defaults.object(forKey: key) == nil {
            if let v = prev.object(forKey: key) { defaults.set(v, forKey: key) }
        }
    }
}
