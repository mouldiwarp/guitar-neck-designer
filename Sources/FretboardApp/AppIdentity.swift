import Foundation

/// Who this build is. The neck beta keeps everything apart from the released Fretboard Modeller: its own window
/// title, its own Application Support folder and its own preferences, so running it never touches the released
/// app's defaults, recent files or settings. Merging the neck work back means changing only this file.
enum AppIdentity {
    static let isNeckBeta = true
    static let name = "Fretboard Modeller Neck Beta"
    /// Folder under ~/Library/Application Support.
    static let supportFolder = "Fretboard Modeller Neck Beta"
    /// Preferences (recent files, SwarfGRBL address). A named suite, so even an unbundled `swift run` stays apart
    /// from the released app's preferences.
    static let defaults = UserDefaults(suiteName: "local.fretboard.modeller.neckbeta.prefs") ?? .standard
}
