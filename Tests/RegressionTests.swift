import AppKit

@main
struct RegressionTests {
    @MainActor static var failures = 0
    @MainActor static var checks = 0
    @MainActor static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        checks += 1
        if condition() { print("PASS: \(name)") }
        else { failures += 1; print("FAIL: \(name)") }
    }
    @MainActor static func image(red: CGFloat = 1, size: Int = 64) -> NSImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: red, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return NSImage(cgImage: ctx.makeImage()!, size: CGSize(width: size, height: size))
    }
    /// Horizontal red ramp: every pixel column has a distinct colour.
    @MainActor static func gradient(width: Int, height: Int) -> NSImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for x in 0..<width {
            ctx.setFillColor(CGColor(red: CGFloat(x) / CGFloat(width - 1), green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
        return NSImage(cgImage: ctx.makeImage()!, size: CGSize(width: width, height: height))
    }
    @MainActor static func main() async {
        _ = NSApplication.shared
        let hoverManager = FloatingWindowManager.shared
        let barOwner = hoverManager.show(image: image(), frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64))
        barOwner.alwaysOnTop = false
        let toolbarFrame = barOwner.regressionDetachToolbar()
        let hoverPoint = CGPoint(x: toolbarFrame.midX, y: toolbarFrame.midY)
        let foreground = hoverManager.show(image: image(), frameInScreen: toolbarFrame.insetBy(dx: -10, dy: -10))
        foreground.alwaysOnTop = true
        foreground.orderFront(nil)
        check(foreground.regressionIsTopmost(at: hoverPoint), "rear detached toolbar does not suppress foreground panel hover")
        barOwner.alwaysOnTop = true
        foreground.alwaysOnTop = false
        barOwner.orderFront(nil)
        check(!foreground.regressionIsTopmost(at: hoverPoint), "front detached toolbar suppresses covered panel hover")
        check(barOwner.regressionIsTopmost(at: hoverPoint), "detached toolbar belongs to its own panel for hover")
        barOwner.regressionHideToolbarWindow()
        check(foreground.regressionIsTopmost(at: hoverPoint), "hidden detached toolbar does not suppress hover")
        barOwner.alwaysOnTop = false
        foreground.alwaysOnTop = true
        foreground.ignoresMouseEvents = true
        _ = barOwner.regressionDetachToolbar()
        check(barOwner.regressionIsTopmost(at: hoverPoint), "click-through foreground panel does not occlude toolbar input")
        foreground.ignoresMouseEvents = false
        barOwner.regressionHideToolbarWindow()
        let badgeFrame = barOwner.regressionDetachBadge()
        let badgePoint = CGPoint(x: badgeFrame.midX, y: badgeFrame.midY)
        foreground.setFrame(badgeFrame.insetBy(dx: -10, dy: -10), display: true)
        foreground.orderFront(nil)
        check(foreground.regressionIsTopmost(at: badgePoint), "rear detached size badge does not suppress foreground hover")
        barOwner.alwaysOnTop = true
        foreground.alwaysOnTop = false
        barOwner.orderFront(nil)
        check(!foreground.regressionIsTopmost(at: badgePoint), "front detached size badge suppresses covered panel hover")
        check(barOwner.regressionIsTopmost(at: badgePoint), "detached size badge belongs to its own panel for hover")
        let overlapFrame = CGRect(x: -12000, y: -12000, width: 64, height: 64)
        let back = hoverManager.show(image: image(), frameInScreen: overlapFrame)
        let front = hoverManager.show(image: image(), frameInScreen: overlapFrame)
        let overlapPoint = CGPoint(x: overlapFrame.midX, y: overlapFrame.midY)
        check(front.regressionIsTopmost(at: overlapPoint) && !back.regressionIsTopmost(at: overlapPoint), "overlapping panels use actual front-to-back order")
        back.orderFront(nil)
        check(back.regressionIsTopmost(at: overlapPoint) && !front.regressionIsTopmost(at: overlapPoint), "hover follows panel reordering after clicks")
        hoverManager.closeAll()
        await Task.yield()
        weak var releasedView: FloatingImageView?
        autoreleasepool {
            let view = FloatingImageView(image: image())
            view.frame.size = CGSize(width: 64, height: 64)
            view.regressionRender()
            releasedView = view
        }
        check(releasedView == nil, "rendered view releases without dropping cache")
        releasedView?.dropCompositeCache()

        let view = FloatingImageView(image: image())
        view.frame.size = CGSize(width: 64, height: 64)
        view.regressionRender()
        check((view.regressionCachedRed(at: CGPoint(x: 32, y: 32)) ?? 0) > 0.9, "composite preserves source pixels")
        view.regressionAddRect()
        view.regressionRender()
        check((view.regressionCacheColor(x: 0.25, y: 0.5)?.greenComponent ?? 0) > 0.9,
              "Retina composite places normalized annotation at the correct pixel")
        check((view.regressionCacheColor(x: 0.5, y: 0.5)?.redComponent ?? 0) > 0.9,
              "annotation cache keeps unmarked source pixels")
        view.regressionExcludeFirstAnnotation(true)
        check((view.regressionCacheColor(x: 0.25, y: 0.5)?.redComponent ?? 0) > 0.9,
              "move preview excludes the original annotation from the cache")
        view.regressionExcludeFirstAnnotation(false)
        check((view.regressionCacheColor(x: 0.25, y: 0.5)?.greenComponent ?? 0) > 0.9,
              "move completion restores the committed annotation in the cache")
        var renderCount = 0
        let lazyImage = NSImage(size: CGSize(width: 64, height: 64), flipped: false) { rect in
            renderCount += 1
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let resized = FloatingImageView(image: lazyImage)
        resized.frame.size = CGSize(width: 64, height: 64)
        resized.regressionRender()
        let initialCount = renderCount
        resized.regressionDraw(size: CGSize(width: 80, height: 80), live: true)
        resized.regressionDraw(size: CGSize(width: 96, height: 96), live: true)
        check(renderCount == initialCount, "live resize reuses raster pixels without invoking source drawing")
        resized.regressionDraw(size: CGSize(width: 96, height: 96), live: false)
        check((resized.regressionCacheColor(x: 0.5, y: 0.5)?.redComponent ?? 0) > 0.9, "settled resize rebuilds a valid composite")
        let p3Context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        p3Context.setFillColor(CGColor(colorSpace: p3Context.colorSpace!, components: [0, 1, 0, 1])!)
        p3Context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let wideView = FloatingImageView(image: NSImage(cgImage: p3Context.makeImage()!, size: CGSize(width: 64, height: 64)))
        wideView.frame.size = CGSize(width: 64, height: 64)
        wideView.regressionRender()
        check(wideView.regressionP3Pixel() == [0, 255, 0, 255], "composite preserves Display P3 source gamut")
        // Re-rendered images (capture stitch, rotate, flip) must keep the source gamut too.
        func p3Center(_ image: NSImage?) -> [UInt8] {
            guard let cg = image?.cgImageRef else { return [] }
            let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
            let offset = (cg.height / 2) * ctx.bytesPerRow + (cg.width / 2) * 4
            return Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
        }
        let p3Image = p3Context.makeImage()!
        let stitched = CaptureCoordinator.stitch(rect: CGRect(x: 8, y: 8, width: 16, height: 16),
            sources: [(screenFrame: CGRect(x: 0, y: 0, width: 32, height: 32), image: p3Image)])
        check(p3Center(stitched) == [0, 255, 0, 255], "capture stitch preserves Display P3 source gamut")
        let p3Panel = FloatingWindowManager.shared.show(image: NSImage(cgImage: p3Image, size: CGSize(width: 64, height: 64)),
            frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64))
        p3Panel.rotate()
        check(p3Center(p3Panel.image) == [0, 255, 0, 255], "rotate preserves Display P3 source gamut")
        p3Panel.flipHorizontal()
        check(p3Center(p3Panel.image) == [0, 255, 0, 255], "flip preserves Display P3 source gamut")
        p3Panel.close()
        // Annotation editing through the real mouse handlers.
        let editPanel = FloatingWindowManager.shared.show(image: image(size: 100),
            frameInScreen: CGRect(x: -10000, y: -10000, width: 100, height: 100))
        let editView = editPanel.contentView as! FloatingImageView
        editView.enterPenMode()
        editView.selectTool(FloatingImageView.AnnotationTool.rect.rawValue)
        editView.regressionDrag(CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 20))
        editView.regressionDrag(CGPoint(x: 60, y: 60), CGPoint(x: 70, y: 70))
        let originalRects = editView.regressionRects
        editView.selectTool(FloatingImageView.AnnotationTool.move.rawValue)
        editView.regressionDrag(CGPoint(x: 15, y: 15), CGPoint(x: 35, y: 15))
        check(editView.regressionRects.count == 2 && editView.regressionRects != originalRects, "move tool repositions the grabbed annotation")
        editView.undoStroke()
        check(editView.regressionRects == originalRects, "undo after move restores the moved annotation, keeping the latest one")
        editView.clearStrokes()
        editView.undoStroke()
        check(editView.regressionRects == originalRects, "undo restores annotations removed by Clear")
        editView.exitPenMode(bake: false)
        editPanel.close()
        // Bake renders what the preview showed.
        let bakePanel = FloatingWindowManager.shared.show(image: gradient(width: 128, height: 128),
            frameInScreen: CGRect(x: -10000, y: -10000, width: 32, height: 32))
        let bakeView = bakePanel.contentView as! FloatingImageView
        let offEdge = bakeView.regressionBakeOffEdgeStroke().flatMap(PixelSampler.init)
        check((offEdge?.color(atTopDownPixel: CGPoint(x: 127, y: 38))?.blueComponent ?? 1) < 0.1, "bake clips strokes past the edge instead of tracing the border")
        let mosaic = bakeView.regressionBakeFullMosaic().flatMap(PixelSampler.init)
        let row = (0..<128).compactMap { mosaic?.color(atTopDownPixel: CGPoint(x: $0, y: 64))?.hexString }
        check(Set(row).count <= 3, "baked mosaic blocks are at least as coarse as the 12pt preview")
        bakePanel.close()
        let zoomPanel = FloatingWindowManager.shared.show(image: image(),
            frameInScreen: CGRect(x: -10000, y: -10000, width: 1600, height: 900))
        (zoomPanel.contentView as! FloatingImageView).regressionZoom(by: 10)
        check(zoomPanel.frame.width == 8192 && abs(zoomPanel.frame.height - 8192 * 900 / 1600) < 1, "zoom stops at the max size without distorting the aspect")
        zoomPanel.close()
        // Drag reuses a committed backing file instead of encoding a temp PNG.
        let dragDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdimg-drag-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dragDirectory, withIntermediateDirectories: true)
        let backing = dragDirectory.appendingPathComponent("capture.png")
        try? image().pngData()?.write(to: backing)
        let dragPanel = FloatingWindowManager.shared.show(image: image(),
            frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64), sourceURL: backing)
        let dragView = dragPanel.contentView as! FloatingImageView
        check(dragView.regressionDragURL() == backing, "drag offers the committed backing file without re-encoding")
        dragPanel.sourceURLIsPending = true
        check(dragView.regressionDragURL().map { $0 != backing } ?? false, "drag of a pending history save uses a temporary PNG")
        dragPanel.sourceURLIsPending = false
        try? FileManager.default.removeItem(at: backing)
        check(dragView.regressionDragURL().map { $0 != backing } ?? false, "drag falls back when the backing file was pruned")
        try? image().pngData()?.write(to: backing)
        dragPanel.rotate()
        let rotatedDrag = dragView.regressionDragURL()
        check(rotatedDrag.map { $0 != backing && NSImage(contentsOf: $0) != nil } ?? false, "drag after rotate exports the transformed image, not the stale file")
        dragPanel.close()
        // Menu thumbnails decode off-main and arrive asynchronously.
        let thumbURLs = (0..<3).map { dragDirectory.appendingPathComponent("thumb-\($0).png") }
        for url in thumbURLs { try? image(size: 256).pngData()?.write(to: url) }
        var delivered: [URL: NSImage?] = [:]
        StatusItemController.decodeThumbnails(thumbURLs + [dragDirectory.appendingPathComponent("missing.png")]) { url, image in
            delivered[url] = image
        }
        check(delivered.isEmpty, "thumbnail decoding does not block the menu build")
        for _ in 0..<200 where delivered.count < 4 { try? await Task.sleep(nanoseconds: 10_000_000) }
        check(thumbURLs.allSatisfy { delivered[$0]??.size.height == 28 }, "decoded thumbnails are delivered at menu row height")
        check(delivered.count == 4 && delivered[dragDirectory.appendingPathComponent("missing.png")]! == nil, "unreadable thumbnail reports nil instead of stalling the rest")
        try? FileManager.default.removeItem(at: dragDirectory)
        let first = view.regressionDragURL()!
        view.image = image(red: 0)
        let second = view.regressionDragURL()!
        let rep = NSImage(contentsOf: second)?.cgImageRef.flatMap(PixelSampler.init)
        check((rep?.color(atTopDownPixel: CGPoint(x: 32, y: 32))?.redComponent ?? 1) < 0.1, "drag exports current image after replacement")
        check(FileManager.default.fileExists(atPath: first.path), "prior drag file stays readable for asynchronous drop receivers")
        try? FileManager.default.removeItem(at: first)
        try? FileManager.default.removeItem(at: second)
        let sizes = view.regressionFontSizes()
        check(Set(sizes).count == 1, "font resize covers Korean and emoji UTF16 range")
        check(ScreenGeometry.pixelRect(forSelection: CGRect(x: 10, y: 20, width: 30, height: 40),
              inScreenFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
              imageSize: CGSize(width: 200, height: 200)) == CGRect(x: 20, y: 80, width: 60, height: 80), "Retina y-up selection maps to top-down pixels")
        let storeDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = CaptureHistoryStore(directory: storeDirectory)
        let clearedSave: Bool = await withCheckedContinuation { continuation in
            store.add(image()) { _, succeeded in continuation.resume(returning: succeeded) }
            store.clear()
        }
        check(!clearedSave && store.entries().isEmpty, "clear invalidates a pending history save")
        let savedURL: URL? = await withCheckedContinuation { continuation in
            store.add(image()) { url, succeeded in continuation.resume(returning: succeeded ? url : nil) }
        }
        check(savedURL != nil && store.entries().count == 1, "history publishes a complete decodable PNG")
        check(savedURL.flatMap { NSImage(contentsOf: $0)?.cgImageRef }?.width == 64, "history preserves native pixels")

        let badDirectory = storeDirectory.appendingPathComponent("not-a-folder")
        try! Data().write(to: badDirectory)
        let badStore = CaptureHistoryStore(directory: badDirectory)
        let failedSave: Bool = await withCheckedContinuation { continuation in
            badStore.add(image()) { _, succeeded in continuation.resume(returning: succeeded) }
        }
        check(!failedSave, "history reports write failure")

        let manager = FloatingWindowManager()
        let prospectiveURL = storeDirectory.appendingPathComponent("pending.png")
        let panel = manager.show(image: image(), frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64), sourceURL: prospectiveURL, sourceURLIsPending: true)
        panel.close()
        await Task.yield()
        manager.reopenLastClosed()
        check(manager.panels.count == 1, "undo-close survives a backing file that is still pending")
        manager.toggleHidden()
        let newPanel = manager.show(image: image(), frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64))
        check(!manager.allHidden && manager.panels.allSatisfy(\.isVisible), "new panel restores consistent hide-all state")
        newPanel.close()
        manager.closeAll()
        await Task.yield()
        let prunedManager = FloatingWindowManager()
        let prunedPanel = prunedManager.show(image: image(), frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64), sourceURL: storeDirectory.appendingPathComponent("already-pruned.png"))
        prunedPanel.close()
        await Task.yield()
        check(prunedManager.regressionClosedBitmapCount() == 0, "previously saved/pruned files do not add decoded bitmaps to undo-close")
        let restoredManager = FloatingWindowManager()
        let completedURL = storeDirectory.appendingPathComponent("completion.png")
        let pendingPanel = restoredManager.show(image: image(), frameInScreen: CGRect(x: -10000, y: -10000, width: 64, height: 64), sourceURL: completedURL, sourceURLIsPending: true)
        pendingPanel.close()
        await Task.yield()
        check(restoredManager.regressionClosedBitmapCount() == 1, "pending history keeps exactly one undo-close bitmap fallback")
        try! image().pngData()!.write(to: completedURL)
        restoredManager.historyWriteCompleted(at: completedURL, succeeded: true)
        check(restoredManager.regressionClosedBitmapCount() == 0, "successful history completion releases undo-close bitmap fallback")
        restoredManager.reopenLastClosed()
        check(restoredManager.panels.first?.image.cgImageRef?.width == 64, "file-backed undo-close still reloads after releasing its bitmap")
        restoredManager.closeAll()
        await Task.yield()
        try? FileManager.default.removeItem(at: storeDirectory)

        check(CaptureCoordinator.shared.regressionDuplicateStart(), "capture reserves session before asynchronous permission lookup")
        check(ScreenGeometry.pointSize(forPixelSize: CGSize(width: 1920, height: 1080),
              screenSize: CGSize(width: 1920, height: 1080), imageSize: CGSize(width: 3840, height: 2160))
              == CGSize(width: 960, height: 540), "fixed pixel input converts Retina pixels to points")
        check(ScreenGeometry.pointSize(forPixelSize: CGSize(width: 1920, height: 1080),
              screenSize: CGSize(width: 1920, height: 1080), imageSize: CGSize(width: 1920, height: 1080))
              == CGSize(width: 1920, height: 1080), "fixed pixel input preserves 1x dimensions")
        check(ScreenGeometry.pointSize(forPixelSize: CGSize(width: CGFloat.infinity, height: 1080),
              screenSize: CGSize(width: 1920, height: 1080), imageSize: CGSize(width: 3840, height: 2160)) == nil,
              "fixed input rejects infinite dimensions")

        let minimumBox = ScreenGeometry.pointSize(forPixelSize: CGSize(width: 4, height: 4),
            screenSize: CGSize(width: 100, height: 100), imageSize: CGSize(width: 200, height: 200))!
        let minimumCrop = ScreenGeometry.pixelRect(forSelection: CGRect(origin: .zero, size: minimumBox),
            inScreenFrame: CGRect(x: 0, y: 0, width: 100, height: 100), imageSize: CGSize(width: 200, height: 200))
        check(minimumCrop.size == CGSize(width: 4, height: 4), "minimum Retina input remains a four-pixel capture")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("HoldImg.Regression.\(UUID().uuidString)"))
        let large = ClipboardService.copy(image(size: 2048), to: pasteboard)
        let latest = ClipboardService.copy(image(size: 8), to: pasteboard)
        await latest?.value
        await large?.value
        let copiedWidth = pasteboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.pixelsWide
        check(copiedWidth == 8, "last image copy wins over slower earlier encoding")
        let delayed = ClipboardService.copy(image(size: 1024), to: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("another app copied this", forType: .string)
        await delayed?.value
        check(pasteboard.string(forType: .string) == "another app copied this", "delayed image copy preserves subsequent external clipboard changes")
        let recognized = await OCRService.copyText(from: image(), to: pasteboard)
        check(!recognized && pasteboard.string(forType: .string) == "another app copied this", "empty OCR keeps existing clipboard contents")
        pasteboard.releaseGlobally()

        let exportDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let pngURL = exportDirectory.appendingPathComponent("image.png")
        let jpgURL = exportDirectory.appendingPathComponent("image.jpg")
        do {
            try await ClipboardService.export(image(), to: pngURL)
            try await ClipboardService.export(image(), to: jpgURL)
            check(NSImage(contentsOf: pngURL)?.cgImageRef?.width == 64, "asynchronous PNG export preserves native size")
            check(NSImage(contentsOf: jpgURL)?.cgImageRef?.width == 64, "asynchronous JPEG export is decodable")
        } catch { check(false, "successful asynchronous exports: \(error)") }
        let earlierExport = Task { try await ClipboardService.export(image(size: 2048), to: pngURL) }
        await Task.yield()
        let laterExport = Task { try await ClipboardService.export(image(size: 8), to: pngURL) }
        do {
            try await laterExport.value
            try await earlierExport.value
            check(NSImage(contentsOf: pngURL)?.cgImageRef?.width == 8, "latest export wins for repeated saves to one destination")
        } catch { check(false, "ordered exports: \(error)") }
        do {
            try await ClipboardService.export(image(), to: exportDirectory.appendingPathComponent("missing/image.png"))
            check(false, "export reports disk errors")
        } catch { check(true, "export reports disk errors") }
        try? FileManager.default.removeItem(at: exportDirectory)
        print("\(checks - failures)/\(checks) checks passed")
        exit(failures == 0 ? 0 : 1)
    }
}
