import SwiftUI
import FretboardKit

/// The user's own default values for every setting, used as the starting point of each new project.
/// Kept in ~/Library/Application Support/Neck Modeller/defaults.json; missing values fall back to the
/// factory defaults, so the file can grow as the app does.
@MainActor
final class AppDefaults: ObservableObject {
    static let shared = AppDefaults()

    @Published var file: DefaultsFile { didSet { if file != oldValue { save() } } }
    @Published private(set) var loadError: String?

    static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppIdentity.supportFolder + "/defaults.json")
    }

    private init() {
        file = DefaultsFile()
        AppIdentity.migrateFromFretboardModeller()
        if let data = try? Data(contentsOf: Self.url) {
            do { file = try DefaultsFile.decode(data) }
            catch { loadError = "Could not read saved defaults (\(error.localizedDescription)); using the factory defaults." }
        }
    }

    var template: ProjectFile { file.template }
    // The Fretboard Defaults page looks after everything but the neck; the Neck Defaults page only the neck.

    /// Whether everything but the neck is at the factory values.
    var isFretboardFactory: Bool {
        var f = file
        f.project.neck = NeckParameters()
        return f == DefaultsFile()
    }

    var isNeckFactory: Bool { file.project.neck == NeckParameters() }

    /// Everything but the neck back to the factory values.
    func resetFretboardToFactory() {
        let neck = file.project.neck
        var f = DefaultsFile()
        f.project.neck = neck
        file = f
    }

    func resetNeckToFactory() { file.project.neck = NeckParameters() }

    /// Takes the given project's current values, all but the neck, as the new defaults (the inlay image and
    /// artwork are not kept).
    func adopt(_ p: ProjectFile) {
        var q = p
        q.neck = file.project.neck
        file.project = q
    }

    /// Takes the given neck as the new neck defaults.
    func adoptNeck(_ n: NeckParameters) { file.project.neck = n }

    private func save() {
        do {
            let url = Self.url
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.encoded().write(to: url, options: .atomic)
            loadError = nil
        } catch {
            loadError = "Could not save defaults: \(error.localizedDescription)"
        }
    }
}
