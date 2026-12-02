
extension FloatingImageView {
    func regressionRender() { rebuildComposite() }
    func regressionDragURL() -> URL? { fileURLForDrag() }
    func regressionFontSizes() -> [CGFloat] {
        showTextInput(at: CGPoint(x: 0, y: bounds.height))
        guard let tv = textEditor else { return [] }
        tv.string = "가😀나"
        adjustTextSize(by: 1)
        var sizes: [CGFloat] = []
        tv.textStorage?.enumerateAttribute(.font,
            in: NSRange(location: 0, length: tv.textStorage?.length ?? 0)) { value, _, _ in
                if let font = value as? NSFont { sizes.append(font.pointSize) }
            }
        cancelTextField()
        return sizes
    }
    func regressionCachedRed(at point: CGPoint) -> CGFloat? {
        guard let cg = compositeCache?.cgImageRef,
              let sampler = PixelSampler(cgImage: cg) else { return nil }
        return sampler.color(atTopDownPixel: point)?.redComponent
    }
    func regressionCacheColor(x: CGFloat, y: CGFloat) -> NSColor? {
        guard let cg = compositeCache?.cgImageRef, let sampler = PixelSampler(cgImage: cg) else { return nil }
        return sampler.color(atTopDownPixel: CGPoint(x: x * CGFloat(cg.width), y: y * CGFloat(cg.height)))
    }
    func regressionDraw(size: CGSize, live: Bool) {
        frame.size = size
        if live { beginLiveResize() } else { endLiveResize() }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(bounds)
        NSGraphicsContext.restoreGraphicsState()
    }
    func regressionAddRect() {
        annotations.append(Annotation(shape: .rect(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)), color: .green, widthNorm: 0.05))
    }
}

extension FloatingImageView {
    func regressionP3Pixel() -> [UInt8] {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        compositeCache?.draw(in: CGRect(x: 0, y: 0, width: 64, height: 64))
        NSGraphicsContext.restoreGraphicsState()
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = 32 * context.bytesPerRow + 32 * 4
        return Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
    }
}

extension FloatingImageView {
    func regressionExcludeFirstAnnotation(_ exclude: Bool) {
        moveExcludedIndex = exclude ? 0 : nil
        invalidateComposite()
        rebuildComposite()
    }
}

extension FloatingImageView {
    /// Real mouse handlers with synthesized events; points are view coordinates.
    func regressionDrag(_ from: CGPoint, _ to: CGPoint) {
        for (type, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] {
            let event = NSEvent.mouseEvent(with: type, location: convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: mouseDown(with: event)
            case .leftMouseDragged: mouseDragged(with: event)
            default: mouseUp(with: event)
            }
        }
    }
    var regressionRects: [CGRect] {
        annotations.compactMap { if case .rect(let r) = $0.shape { r } else { nil } }
    }
    private func regressionBake(_ shape: Annotation.Shape) -> CGImage? {
        annotations = [Annotation(shape: shape, color: .blue, widthNorm: 0.05)]
        defer { annotations = [] }
        return bakeAnnotations()?.cgImageRef
    }
    func regressionBakeOffEdgeStroke() -> CGImage? {
        regressionBake(.freehand([CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1.5, y: 0.5),
                                  CGPoint(x: 1.5, y: 0.9), CGPoint(x: 0.5, y: 0.9)]))
    }
    func regressionBakeFullMosaic() -> CGImage? {
        regressionBake(.mosaic(CGRect(x: 0, y: 0, width: 1, height: 1)))
    }
    func regressionZoom(by factor: CGFloat) { zoom(by: factor, anchoredAt: CGPoint(x: bounds.midX, y: bounds.midY)) }
}
