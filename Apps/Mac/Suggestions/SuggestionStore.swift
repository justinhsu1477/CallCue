import CallCueCore
import Foundation

/// Keeps the pending list between launches. Suggestions are the only thing from a call that may be
/// saved, and each is erased once it is handled or its day has passed (ADR-0003).
@MainActor
final class SuggestionStore {
    enum LoadError: Error {
        /// The file is still there but could not be read. It is left alone from now on.
        case unreadable
        /// The file made no sense and was erased.
        case undecodable
    }

    /// Nil keeps everything in memory, for tests.
    private let folder: URL?
    private var mayWrite = true
    private var file: URL? { folder?.appending(path: "pending.json") }

    static let userFolder = URL.applicationSupportDirectory.appending(
        path: Bundle.main.bundleIdentifier ?? "CallCue", directoryHint: .isDirectory)

    init(folder: URL?) {
        self.folder = folder
    }

    /// Reserves the folder for this copy of the app until it quits. Two copies would overwrite each
    /// other's list and could bring back a suggestion that is already on the calendar.
    ///
    /// - Returns: False when another copy is running.
    func claim() -> Bool {
        guard let folder else { return true }
        try? createFolder(folder)
        let path = folder.appending(path: "in-use.lock").path
        // Stays open on purpose. macOS releases the lock when the app quits or crashes.
        let lock = open(path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        return lock >= 0 || errno != EWOULDBLOCK
    }

    func load() throws(LoadError) -> PendingList {
        guard let file else { return PendingList() }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return PendingList()
        } catch {
            mayWrite = false
            throw .unreadable
        }
        do {
            return try JSONDecoder().decode(PendingList.self, from: data)
        } catch {
            // It may hold a quote from a call, which must not stay forever.
            try? FileManager.default.removeItem(at: file)
            throw .undecodable
        }
    }

    /// Does nothing after `unreadable`, so the suggestions in that file are not lost.
    func save(_ list: PendingList) throws {
        guard let folder, let file, mayWrite else { return }
        try createFolder(folder)
        try JSONEncoder().encode(list).write(to: file, options: .atomic)
    }

    private func createFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A backup would keep suggestions long after they are erased here.
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }
}
