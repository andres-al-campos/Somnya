import Foundation
import UIKit

/// Sync finished nights into a folder picked once in the system folder picker — usually the Mac's
/// `analysis/sessions/` shared over SMB and connected in Files. The platform does the networking, so
/// there's no server, no IP to type and no local-network permission; the same button works for a USB
/// drive or any other Files location.
///
/// "Missing" is decided by what's in the folder, not by `exportedAt`: files deleted on the Mac come
/// back on the next sync.
@MainActor
enum FolderSync {
    nonisolated private static let bookmarkKey = "syncFolderBookmark"
    private static let nameKey = "syncFolderName"

    /// The picked folder's name, for the menu. Saved when the folder is picked, because resolving the
    /// bookmark to learn it can wait on the network: on the main thread that held History closed.
    static func folderName() -> String? {
        UserDefaults.standard.string(forKey: nameKey)
    }

    /// The name for a folder picked before the name was saved, looked up once off the main thread.
    static func backfillFolderName() async -> String? {
        if let name = folderName() { return name }
        guard UserDefaults.standard.data(forKey: bookmarkKey) != nil,
              let url = await Task.detached(operation: { resolve() }).value else { return nil }
        UserDefaults.standard.set(url.lastPathComponent, forKey: nameKey)
        return url.lastPathComponent
    }

    /// The folder picked last time, or nil if none was picked or its bookmark no longer resolves.
    /// Can wait on the network (an SMB share that's asleep), so it runs off the main thread.
    nonisolated private static func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale { try? saveBookmark(url) }
        return url
    }

    static func setFolder(_ url: URL) throws {
        try saveBookmark(url)
        UserDefaults.standard.set(url.lastPathComponent, forKey: nameKey)
    }

    nonisolated private static func saveBookmark(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw SyncError.noAccess }
        defer { url.stopAccessingSecurityScopedResource() }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    /// Write every night the folder doesn't have yet, one at a time — serializing them all up front
    /// would hold the whole backlog (tens of MB a night) in memory at once. Returns how many were written.
    static func sync(_ sessions: [SleepSession], progress: (Int, Int) -> Void) async throws -> Int {
        guard UserDefaults.standard.data(forKey: bookmarkKey) != nil else { throw SyncError.noFolder }
        // Off the main thread, so the progress overlay paints while an asleep Mac keeps it waiting.
        let opened: Result<(URL, Set<String>), SyncError> = await Task.detached(priority: .userInitiated) {
            guard let folder = resolve(), folder.startAccessingSecurityScopedResource() else {
                return .failure(.unreachable)
            }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                folder.stopAccessingSecurityScopedResource()
                return .failure(.unreachable)
            }
            return .success((folder, Set(names)))
        }.value
        let (folder, present) = try opened.get()
        defer { folder.stopAccessingSecurityScopedResource() }

        // iOS suspends the app soon after the screen locks or it's left, and a write over SMB stops
        // with it: the first backlog sync stalled mid-night that way. So keep the screen on while it
        // runs, and ask for grace time if it's backgrounded anyway. Restore the idle setting rather
        // than clearing it, since tracking keeps the screen on too.
        let app = UIApplication.shared
        let wasIdleDisabled = app.isIdleTimerDisabled
        app.isIdleTimerDisabled = true
        var grace = UIBackgroundTaskIdentifier.invalid
        grace = app.beginBackgroundTask(withName: "FolderSync") {
            app.endBackgroundTask(grace)
            grace = .invalid
        }
        defer {
            app.isIdleTimerDisabled = wasIdleDisabled
            if grace != .invalid { app.endBackgroundTask(grace) }
        }

        // The Mac compresses its archive (scripts/compress-sessions.sh), so a night there as
        // .json.gz is already synced; copying it again would bring back a night stripped of its raw streams.
        let missing = sessions.filter {
            let name = SessionJSON.fileName(for: $0)
            return !present.contains(name) && !present.contains(name + ".gz")
        }

        for (i, session) in missing.enumerated() {
            progress(i + 1, missing.count)
            // make() reads managed objects, so it stays on the main actor; the write (slow over SMB)
            // goes off-main so the progress overlay keeps painting.
            let data = try SessionJSON.make(from: session)
            let url = folder.appendingPathComponent(SessionJSON.fileName(for: session))
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: url, options: .atomic)
            }.value
            session.exportedAt = Date()
        }
        return missing.count
    }

    enum SyncError: LocalizedError {
        case noFolder, noAccess, unreachable
        var errorDescription: String? {
            switch self {
            case .noFolder:
                return "No sync folder chosen. Open the Export menu, tap Choose sync folder, and pick a folder."
            case .noAccess:
                return "Somnya wasn't given access to that folder. Choose it again from the Export menu."
            case .unreachable:
                return "Can't reach the sync folder. Wake the Mac, check the phone is on the same Wi-Fi, open the folder once in the Files app to reconnect, then try again. If it still fails, choose the folder again."
            }
        }
    }
}
