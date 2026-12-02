import AppKit
import UniformTypeIdentifiers
import Darwin

extension NSImage {
    var cgImageRef: CGImage? {
        cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func pngData() -> Data? {
        guard let cg = cgImageRef else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    func jpegData(quality: CGFloat = 0.92) -> Data? {
        guard let cg = cgImageRef else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(
            using: .jpeg,
            properties: [.compressionFactor: quality]
        )
    }
}

@MainActor
enum ClipboardService {
    struct WriteRequest {
        let id: UUID
        let changeCount: Int
        let name: String
    }
    private static var latestRequests: [String: UUID] = [:]
    private static var latestExports: [URL: UUID] = [:]

    static func beginWrite(to pasteboard: NSPasteboard) -> WriteRequest {
        let request = WriteRequest(id: UUID(), changeCount: pasteboard.changeCount,
                                   name: pasteboard.name.rawValue)
        latestRequests[request.name] = request.id
        return request
    }

    /// A later HoldImg request or another app's copy wins over delayed work.
    @discardableResult
    static func finishWrite(_ request: WriteRequest, to pasteboard: NSPasteboard,
                            objects: [NSPasteboardWriting]) -> Bool {
        guard latestRequests[request.name] == request.id else { return false }
        latestRequests.removeValue(forKey: request.name)
        guard pasteboard.name.rawValue == request.name,
              pasteboard.changeCount == request.changeCount, !objects.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(objects)
    }

    @discardableResult
    static func copy(_ image: NSImage, to pasteboard: NSPasteboard = .general) -> Task<Void, Never>? {
        guard let cg = image.cgImageRef else { return nil }
        let request = beginWrite(to: pasteboard)
        return Task {
            let (png, tiff) = await Task.detached(priority: .userInitiated) {
                let rep = NSBitmapImageRep(cgImage: cg)
                return (rep.representation(using: .png, properties: [:]), rep.tiffRepresentation)
            }.value
            let item = NSPasteboardItem()
            if let png { item.setData(png, forType: .png) }
            if let tiff { item.setData(tiff, forType: .tiff) }
            finishWrite(request, to: pasteboard, objects: png != nil || tiff != nil ? [item] : [])
        }
    }

    static func imageFromPasteboard() -> NSImage? {
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb) { return image }
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first,
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }

    /// NSSavePanel for PNG/JPEG export.
    @MainActor
    static func saveWithPanel(image: NSImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = defaultFilename()
        panel.canCreateDirectories = true
        if let dir = SettingsStore.shared.saveDirectory {
            panel.directoryURL = dir
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await export(image, to: url)
            } catch {
                let alert = NSAlert(error: error)
                alert.messageText = L10n.tr("이미지를 저장하지 못했습니다")
                alert.runModal()
            }
        }
    }

    /// Snapshot AppKit state on main; encoding and disk IO stay off-main.
    static func export(_ image: NSImage, to url: URL) async throws {
        guard let cg = image.cgImageRef else { throw CocoaError(.fileWriteUnknown) }
        let destination = url.standardizedFileURL
        let request = UUID()
        latestExports[destination] = request
        let stagedURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".holdimg-export-\(UUID().uuidString)")
        defer {
            if latestExports[destination] == request { latestExports.removeValue(forKey: destination) }
            try? FileManager.default.removeItem(at: stagedURL)
        }
        let isJPEG = ["jpg", "jpeg"].contains(destination.pathExtension.lowercased())
        do {
            try await Task.detached(priority: .userInitiated) {
                let rep = NSBitmapImageRep(cgImage: cg)
                let data = rep.representation(using: isJPEG ? .jpeg : .png,
                                              properties: isJPEG ? [.compressionFactor: 0.92] : [:])
                guard let data else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: stagedURL, options: .atomic)
            }.value
        } catch {
            // Errors from superseded requests must not obscure a later save.
            guard latestExports[destination] == request else { return }
            throw error
        }
        guard latestExports[destination] == request else { return }
        // Same-directory POSIX rename is an atomic replacement, including
        // an existing destination. Commit order is controlled on main.
        // Read errno inside the closure: buffer cleanup may clobber it.
        let failure = stagedURL.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target in
                guard let source, let target else { return EINVAL }
                return rename(source, target) == 0 ? 0 : errno
            }
        }
        if failure != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure)) }
    }

    static func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "HoldImg-\(formatter.string(from: Date())).png"
    }
}
