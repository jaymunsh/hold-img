import AppKit

/// Keeps the most recent captures as PNG files on disk so they can be re-floated.
@MainActor
final class CaptureHistoryStore {
    static let shared = CaptureHistoryStore()

    struct Entry {
        let url: URL
        let date: Date
    }

    private let directory: URL
    private let fileManager = FileManager.default
    private var generation = 0

    /// On-disk folder holding the history PNGs — exposed for Finder reveal.
    var directoryURL: URL { directory }

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory,
                                        in: .userDomainMask)[0]
            self.directory = base.appendingPathComponent("HoldImg/History",
                                                         isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directory,
                                         withIntermediateDirectories: true)
    }

    /// Returns a prospective URL immediately. Completion runs on main after
    /// the atomic commit (or failure), so undo-close can release its fallback.
    @discardableResult
    func add(_ image: NSImage,
             completion: (@MainActor (URL, Bool) -> Void)? = nil) -> URL? {
        guard let cg = image.cgImageRef else { return nil }
        let name = Self.filenameFormatter.string(from: Date())
            + "-\(UUID().uuidString.prefix(6)).png"
        let url = directory.appendingPathComponent(name)
        let temporaryURL = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        let saveGeneration = generation
        Task { [weak self] in
            // Only the tiny rename/commit is on main. Hidden staging files
            // never appear in menus and clear() can invalidate pending saves.
            let staged = await Task.detached(priority: .utility) {
                guard let data = NSBitmapImageRep(cgImage: cg)
                    .representation(using: .png, properties: [:]) else { return false }
                do {
                    try data.write(to: temporaryURL, options: .atomic)
                    return true
                } catch {
                    NSLog("HoldImg history staging failed: %@", error.localizedDescription)
                    return false
                }
            }.value
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            guard let self, staged, self.generation == saveGeneration else {
                completion?(url, false)
                return
            }
            do {
                try self.fileManager.moveItem(at: temporaryURL, to: url)
                self.prune()
                completion?(url, self.fileManager.fileExists(atPath: url.path))
            } catch {
                NSLog("HoldImg history commit failed: %@", error.localizedDescription)
                completion?(url, false)
            }
        }
        return url
    }

    /// Newest first.
    @MainActor
    func entries() -> [Entry] {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return files
            .filter { $0.pathExtension.lowercased() == "png" }
            .map { url in
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                return Entry(url: url, date: date)
            }
            .sorted { $0.date > $1.date }
    }

    @MainActor
    func prune() {
        let limit = SettingsStore.shared.historyLimit
        let all = entries()
        for entry in all.dropFirst(max(0, limit)) {
            delete(entry.url)
        }
    }

    @MainActor
    func clear() {
        generation += 1
        for entry in entries() {
            delete(entry.url)
        }
    }

    /// Settings-gated: Trash when enabled, permanent delete otherwise.
    @MainActor
    private func delete(_ url: URL) {
        if SettingsStore.shared.trashOnHistoryPurge {
            try? fileManager.trashItem(at: url, resultingItemURL: nil)
        } else {
            try? fileManager.removeItem(at: url)
        }
    }

    private static let filenameFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}
