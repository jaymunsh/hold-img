import AppKit
import ScreenCaptureKit

/// Fullscreen overlay over one display: shows the frozen frame dimmed,
/// lets the user drag-select a region or click a window.
final class CaptureOverlayWindow: NSWindow {
    let screenFrame: CGRect
    let imageSize: CGSize
    private let overlayView: CaptureOverlayView

    init(displayFrame: DisplayFrame,
         mode: CaptureCoordinator.Mode,
         windows: [SCWindow],
         coordinator: CaptureCoordinator) {
        screenFrame = displayFrame.screen.frame
        imageSize = CGSize(width: displayFrame.image.width, height: displayFrame.image.height)
        overlayView = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: displayFrame.screen.frame.size),
            displayFrame: displayFrame,
            mode: mode,
            windows: windows,
            coordinator: coordinator
        )
        super.init(
            contentRect: displayFrame.screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        overlayView.overlayWindow = self
        contentView = overlayView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class CaptureOverlayView: NSView {
    weak var overlayWindow: CaptureOverlayWindow?

    private let coordinator: CaptureCoordinator
    private let mode: CaptureCoordinator.Mode
    private let displayImage: NSImage
    /// Frozen frame with the dim applied, rendered once — drawing it per
    /// mouse event is the main cost, so it is precomposited at init.
    private let backdropImage: NSImage
    private let frozenCGImage: CGImage
    /// Full RGBA copy of the display (~60MB on Retina) — built lazily since
    /// the loupe is off by default and most captures never sample a pixel.
    private lazy var sampler: PixelSampler? = PixelSampler(cgImage: frozenCGImage)
    private let imageSize: CGSize

    /// Candidate windows for .window mode, in view coordinates, front to back.
    private let windowRects: [(rect: CGRect, window: SCWindow)]

    private var dragStart: CGPoint?
    private var selection: CGRect = .zero
    private var cursor: CGPoint?
    private var hoveredWindowIndex: Int?
    private var copiedFlashUntil: Date?
    /// Shared across displays so the toggle applies regardless of which
    /// overlay currently holds key status. Off by default.
    private static var loupeEnabled = false

    /// Aspect ratio (w/h) the drag selection is locked to, if any.
    private var aspectLock: CGFloat?
    /// Exact-size capture box that follows the cursor until clicked.
    private var fixedSize: CGSize?
    private var constraintLabel = L10n.tr("자유")
    private var sizeField: NSTextField?

    init(frame: NSRect,
         displayFrame: DisplayFrame,
         mode: CaptureCoordinator.Mode,
         windows: [SCWindow],
         coordinator: CaptureCoordinator) {
        self.coordinator = coordinator
        self.mode = mode
        imageSize = CGSize(width: displayFrame.image.width, height: displayFrame.image.height)
        displayImage = NSImage(cgImage: displayFrame.image,
                               size: displayFrame.screen.frame.size)
        frozenCGImage = displayFrame.image

        // Precomposite the dimmed backdrop at native pixel size.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: displayFrame.image.width,
                                   pixelsHigh: displayFrame.image.height,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,
                                   bitsPerPixel: 0)!
        if let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
            let px = CGRect(x: 0, y: 0,
                            width: displayFrame.image.width,
                            height: displayFrame.image.height)
            ctx.draw(displayFrame.image, in: px)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.45).cgColor)
            ctx.fill(px)
        }
        rep.size = displayFrame.screen.frame.size
        backdropImage = NSImage(size: displayFrame.screen.frame.size)
        backdropImage.addRepresentation(rep)
        let primaryH = ScreenGeometry.primaryScreenHeight
        let origin = displayFrame.screen.frame.origin
        windowRects = windows.map { window in
            let appKit = ScreenGeometry.appKitRect(fromCG: window.frame,
                                                   primaryScreenHeight: primaryH)
            return (rect: appKit.offsetBy(dx: -origin.x, dy: -origin.y), window: window)
        }
        super.init(frame: frame)
        let tracking = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(tracking)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    // MARK: - Events

    override func mouseDown(with event: NSEvent) {
        let p = clampToBounds(convert(event.locationInWindow, from: nil))
        switch mode {
        case .region:
            if let size = fixedSize {
                // Fixed-size box: click commits the capture at this spot.
                selection = clampedBox(centeredAt: p, size: size)
                if let overlayWindow {
                    coordinator.overlay(overlayWindow, didSelect: selection)
                }
                return
            }
            dragStart = p
            selection = CGRect(origin: p, size: .zero)
        case .window:
            if let index = hoveredWindowIndex, let overlayWindow {
                coordinator.overlay(overlayWindow, didPick: windowRects[index].window)
            }
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let oldCursor = cursor, oldSelection = selection
        let p = clampToBounds(convert(event.locationInWindow, from: nil))
        cursor = p
        if let start = dragStart {
            selection = constrainedRect(from: start, to: p)
        }
        invalidateDynamic(oldCursor: oldCursor, oldSelection: oldSelection)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStart = nil
            needsDisplay = true
        }
        guard mode == .region, fixedSize == nil, let overlayWindow else { return }
        let rect = constrainedRect(from: dragStart ?? selection.origin,
                                   to: clampToBounds(convert(event.locationInWindow, from: nil)))
        coordinator.overlay(overlayWindow, didSelect: rect)
    }

    override func mouseMoved(with event: NSEvent) {
        // Keys should go to the overlay the cursor is actually on.
        window?.makeKey()
        let oldCursor = cursor, oldSelection = selection, oldHover = hoveredWindowIndex
        let p = convert(event.locationInWindow, from: nil)
        cursor = p
        if let size = fixedSize {
            selection = clampedBox(centeredAt: p, size: size)
        }
        if mode == .window {
            hoveredWindowIndex = windowRects.firstIndex { $0.rect.contains(p) }
        }
        invalidateDynamic(oldCursor: oldCursor, oldSelection: oldSelection)
        // The title label sits left of the window (clamped anywhere on screen),
        // so a hover change repaints fully; it happens once per window crossed.
        if hoveredWindowIndex != oldHover { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        let oldCursor = cursor
        cursor = nil
        invalidateDynamic(oldCursor: oldCursor, oldSelection: .zero)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            if let overlayWindow { coordinator.overlayDidCancel(overlayWindow) }
            return
        }
        // Match on keyCode, not characters — a non-Latin input source would
        // turn letter keys into jamo and silently break the shortcuts.
        if mode == .region {
            switch event.keyCode {
            case 18: setConstraint(nil, nil, L10n.tr("자유"))
            case 19: setConstraint(1, nil, "1:1")
            case 20: setConstraint(4.0 / 3.0, nil, "4:3")
            case 21: setConstraint(16.0 / 9.0, nil, "16:9")
            case 23: setConstraint(1.6, nil, "16:10")
            case 22: showSizeInput()
            case 46: Self.loupeEnabled.toggle() // M
            case 8: // C
                if let cursor, let color = colorAtViewPoint(cursor) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(color.hexString, forType: .string)
                    copiedFlashUntil = Date().addingTimeInterval(0.8)
                    // Revert the "copied" label even if the mouse stays still.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
                        guard let self, let cursor = self.cursor else { return }
                        self.setNeedsDisplay(self.loupeZone(around: cursor))
                    }
                }
            default:
                super.keyDown(with: event)
            }
            // A ratio key pressed mid-drag reshapes the in-flight selection
            // from its anchor right away instead of waiting for the next
            // mouse event.
            if let start = dragStart, let cursor {
                selection = constrainedRect(from: start, to: cursor)
            }
            needsDisplay = true
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        backdropImage.draw(in: bounds)

        switch mode {
        case .region: drawRegionMode()
        case .window: drawWindowMode()
        }
        drawHint()
        if Self.loupeEnabled, let cursor { drawLoupe(at: cursor) }
    }

    private func drawRegionMode() {
        guard !selection.isEmpty else { return }
        displayImage.draw(in: selection, from: selection, operation: .sourceOver, fraction: 1)
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let path = NSBezierPath(rect: selection)
        path.lineWidth = 1
        path.stroke()
        drawLabel("\(Int(selection.width)) × \(Int(selection.height))",
                  near: CGPoint(x: selection.maxX, y: selection.maxY))
    }

    private func drawWindowMode() {
        guard let index = hoveredWindowIndex else { return }
        let rect = windowRects[index].rect
        NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        rect.fill()
        NSColor.controlAccentColor.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2
        path.stroke()
        if let name = windowRects[index].window.title, !name.isEmpty {
            drawLabel(name, near: CGPoint(x: rect.minX, y: rect.maxY + 4))
        }
    }

    /// One piece of the hint bar: a keycap chip (optionally highlighted as
    /// the active choice), plain label text, a thin divider, or extra space.
    private enum HintItem {
        case key(String, active: Bool = false)
        case text(String)
        case divider
        case gap(CGFloat)
    }

    private func drawHint() {
        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.85),
        ]
        let rowH: CGFloat = 18, itemGap: CGFloat = 6, rowGap: CGFloat = 8
        let padX: CGFloat = 14, padY: CGFloat = 10

        func itemWidth(_ item: HintItem) -> CGFloat {
            switch item {
            case .key(let s, _):
                return max(22, NSAttributedString(string: s, attributes: keyAttrs).size().width + 14)
            case .text(let s):
                return NSAttributedString(string: s, attributes: labelAttrs).size().width
            case .divider: return 11
            case .gap(let w): return w
            }
        }

        // MARK: Compose rows
        let actionRow: [HintItem]
        var ratioRow: [HintItem]?
        switch mode {
        case .window:
            actionRow = [.text(L10n.tr("클릭 — 캡처할 윈도우 선택")), .divider,
                         .key("Esc"), .text(L10n.tr("취소"))]
        case .region:
            if fixedSize != nil {
                actionRow = [.text(L10n.tr("클릭으로 %@ 캡처", constraintLabel)), .divider,
                             .key("M"), .text(L10n.tr("돋보기")), .gap(8),
                             .key("6"), .text(L10n.tr("크기 변경")), .gap(8),
                             .key("1"), .text(L10n.tr("해제")), .gap(8),
                             .key("Esc"), .text(L10n.tr("취소"))]
            } else {
                actionRow = [.text(L10n.tr("드래그로 영역 선택")), .divider,
                             .key("M"), .text(L10n.tr("돋보기")), .gap(8),
                             .key("C"), .text(L10n.tr("컬러 복사")), .gap(8),
                             .key("Esc"), .text(L10n.tr("취소"))]
            }
            let ratios: [(String, Bool)] = [
                (L10n.tr("1. 자유"),   aspectLock == nil && fixedSize == nil),
                ("2. 1:1",    aspectLock == 1),
                ("3. 4:3",    aspectLock == 4.0 / 3.0),
                ("4. 16:9",   aspectLock == 16.0 / 9.0),
                ("5. 16:10",  aspectLock == 1.6),
                (L10n.tr("6. 직접입력"), fixedSize != nil),
            ]
            ratioRow = [.text(L10n.tr("비율")), .gap(4)]
                + ratios.map { HintItem.key($0.0, active: $0.1) }
        }

        let rows = [actionRow, ratioRow].compactMap { $0 }
        let rowWidths = rows.map { row in
            row.map(itemWidth).reduce(0, +) + CGFloat(row.count - 1) * itemGap
        }
        let cardW = (rowWidths.max() ?? 0) + padX * 2
        let cardH = padY * 2 + CGFloat(rows.count) * rowH + CGFloat(rows.count - 1) * rowGap
        let card = CGRect(x: (bounds.width - cardW) / 2,
                          y: bounds.height - cardH - 22,
                          width: cardW, height: cardH)

        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).fill()
        NSColor.white.withAlphaComponent(0.12).setStroke()
        NSBezierPath(roundedRect: card.insetBy(dx: 0.5, dy: 0.5),
                     xRadius: 9.5, yRadius: 9.5).stroke()

        // MARK: Draw rows
        var y = card.maxY - padY - rowH
        for (ri, row) in rows.enumerated() {
            var x = card.midX - rowWidths[ri] / 2
            for item in row {
                let w = itemWidth(item)
                switch item {
                case .key(let s, let active):
                    let chip = CGRect(x: x, y: y + 1, width: w, height: rowH - 2)
                    (active ? NSColor.controlAccentColor
                            : NSColor.white.withAlphaComponent(0.14)).setFill()
                    NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5).fill()
                    let str = NSAttributedString(string: s, attributes: keyAttrs)
                    str.draw(at: CGPoint(x: x + (w - str.size().width) / 2,
                                         y: y + (rowH - str.size().height) / 2))
                case .text(let s):
                    let str = NSAttributedString(string: s, attributes: labelAttrs)
                    str.draw(at: CGPoint(x: x, y: y + (rowH - str.size().height) / 2))
                case .divider:
                    NSColor.white.withAlphaComponent(0.25).setFill()
                    CGRect(x: x + 5, y: y + 3, width: 1, height: rowH - 6).fill()
                case .gap:
                    break
                }
                x += w + itemGap
            }
            y -= rowH + rowGap
        }
    }

    private func drawLabel(_ text: String, near point: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        var p = CGPoint(x: point.x - size.width - 6, y: point.y + 6)
        p.x = min(max(p.x, 4), bounds.width - size.width - 8)
        p.y = min(max(p.y, 4), bounds.height - size.height - 8)
        let bg = CGRect(x: p.x - 4, y: p.y - 3,
                        width: size.width + 8, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        str.draw(at: p)
    }

    private func drawLoupe(at point: CGPoint) {
        let loupeSize: CGFloat = 120
        let pixelSpan: CGFloat = 11 // view points sampled across the loupe
        var origin = CGPoint(x: point.x + 18, y: point.y + 18)
        if origin.x + loupeSize > bounds.maxX - 8 { origin.x = point.x - loupeSize - 18 }
        if origin.y + loupeSize > bounds.maxY - 8 { origin.y = point.y - loupeSize - 18 }
        let loupeRect = CGRect(origin: origin, size: CGSize(width: loupeSize, height: loupeSize))

        let source = CGRect(x: point.x - pixelSpan / 2, y: point.y - pixelSpan / 2,
                            width: pixelSpan, height: pixelSpan)
        NSGraphicsContext.current?.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        displayImage.draw(in: loupeRect, from: source, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.current?.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.9).setStroke()
        let border = NSBezierPath(roundedRect: loupeRect, xRadius: 6, yRadius: 6)
        border.lineWidth = 1.5
        border.stroke()

        // Crosshair on the center pixel.
        let cell = loupeSize / pixelSpan
        let center = CGRect(x: loupeRect.midX - cell / 2, y: loupeRect.midY - cell / 2,
                            width: cell, height: cell)
        NSColor.systemRed.withAlphaComponent(0.9).setStroke()
        NSBezierPath(rect: center).stroke()

        if let color = colorAtViewPoint(point) {
            let hex = color.hexString
            let isFlash = copiedFlashUntil.map { $0 > Date() } ?? false
            drawLabel(isFlash ? L10n.tr("%@ 복사됨", hex) : hex,
                      near: CGPoint(x: loupeRect.midX, y: loupeRect.minY - 26))
        }
    }

    // MARK: - Helpers

    /// Redraw only the regions that can change between mouse events instead
    /// of repainting the whole display image each time.
    private func invalidateDynamic(oldCursor: CGPoint?, oldSelection: CGRect) {
        for sel in [oldSelection, selection] where !sel.isEmpty {
            setNeedsDisplay(sel.insetBy(dx: -100, dy: -50))
        }
        for c in [oldCursor, cursor].compactMap({ $0 }) {
            setNeedsDisplay(loupeZone(around: c))
        }
    }

    /// Rect that contains the loupe and its HEX label wherever it is placed —
    /// a left-flipped loupe puts the longer "copied" label ~200pt left.
    private func loupeZone(around p: CGPoint) -> CGRect {
        CGRect(x: p.x - 260, y: p.y - 190, width: 420, height: 340)
    }

    private func setConstraint(_ ratio: CGFloat?, _ size: CGSize?, _ label: String) {
        aspectLock = ratio
        fixedSize = size
        constraintLabel = label
    }

    /// Drag rect honoring the active aspect lock.
    private func constrainedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        var w = abs(b.x - a.x), h = abs(b.y - a.y)
        if let r = aspectLock {
            if w / max(h, 1) > r { w = h * r } else { h = w / r }
        }
        let x = b.x >= a.x ? a.x : a.x - w
        let y = b.y >= a.y ? a.y : a.y - h
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// A `size` box centered on `p`, clamped inside the view.
    private func clampedBox(centeredAt p: CGPoint, size: CGSize) -> CGRect {
        let w = min(size.width, bounds.width)
        let h = min(size.height, bounds.height)
        let sx = imageSize.width / bounds.width, sy = imageSize.height / bounds.height
        let x = min(max(p.x - w / 2, bounds.minX), bounds.maxX - w)
        let y = min(max(p.y - h / 2, bounds.minY), bounds.maxY - h)
        return CGRect(x: (x * sx).rounded(.down) / sx,
                      y: (y * sy).rounded(.down) / sy, width: w, height: h)
    }

    private func showSizeInput() {
        guard sizeField == nil else { return }
        let field = NSTextField(frame: NSRect(x: bounds.midX - 90,
                                              y: bounds.height - 100,
                                              width: 180, height: 26))
        field.placeholderString = "1920x1080"
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.alignment = .center
        field.target = self
        field.action = #selector(commitSizeInput(_:))
        field.delegate = self
        addSubview(field)
        sizeField = field
        window?.makeFirstResponder(field)
    }

    @objc private func commitSizeInput(_ sender: NSTextField) {
        // Grab the first two numbers regardless of separator (x, ×, space, ...).
        let nums = sender.stringValue
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .filter { !$0.isEmpty }
            .compactMap(Double.init)
        dismissSizeInput()
        if nums.count >= 2,
           let points = ScreenGeometry.pointSize(
               forPixelSize: CGSize(width: nums[0], height: nums[1]),
               screenSize: bounds.size, imageSize: imageSize) {
            let pxW = Int((points.width * imageSize.width / bounds.width).rounded())
            let pxH = Int((points.height * imageSize.height / bounds.height).rounded())
            setConstraint(nil, points, "\(pxW)×\(pxH)")
            if let cursor { selection = clampedBox(centeredAt: cursor, size: points) }
            needsDisplay = true
        } else {
            NSSound.beep()
        }
    }

    private func dismissSizeInput() {
        sizeField?.removeFromSuperview()
        sizeField = nil
        window?.makeFirstResponder(self)
    }

    private func colorAtViewPoint(_ p: CGPoint) -> NSColor? {
        guard let sampler, bounds.width > 0, bounds.height > 0 else { return nil }
        let px = p.x / bounds.width * imageSize.width
        let py = (bounds.height - p.y) / bounds.height * imageSize.height
        return sampler.color(atTopDownPixel: CGPoint(x: px, y: py))
    }

    private func clampToBounds(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, bounds.minX), bounds.maxX),
                y: min(max(p.y, bounds.minY), bounds.maxY))
    }
}

extension CaptureOverlayView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismissSizeInput()
            return true
        }
        return false
    }
}
