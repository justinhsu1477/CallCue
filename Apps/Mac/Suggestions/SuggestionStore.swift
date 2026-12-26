import CallCueCore
import Foundation

/// Keeps the pending list between launches. Suggestions are the only thing from a call that may be
/// saved, and each is erased once it is handled or its day has passed (ADR-0003).
struct SuggestionStore {
    private let folder = URL.applicationSupportDirectory.appending(
        path: Bundle.main.bundleIdentifier ?? "CallCue", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "pending.json") }

    func load() throws -> PendingList {
        guard FileManager.default.fileExists(atPath: file.path) else { return PendingList() }
        return try JSONDecoder().decode(PendingList.self, from: Data(contentsOf: file))
    }

    func save(_ list: PendingList) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A backup would keep suggestions long after they are erased here.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(list).write(to: file, options: .atomic)
    }
}
