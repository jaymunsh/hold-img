import AppKit
import ScreenCaptureKit

@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    enum Mode {
        case region
        case window
    }

    private var overlayWindows: [CaptureOverlayWindow] = []
    private var frozenFrames: [DisplayFrame] = []
    private var capturableWindows: [SCWindow] = []

    /// Last region captured, in global AppKit coordinates. Used for re-capture.
    private(set) var lastCaptureRect: CGRect?

    private enum State { case idle, preparing, selecting, finishing }
    private var state: State = .idle
    private var sessionID: UUID?
    private var sessionTask: Task<Void, Never>?

    var isCapturing: Bool { state != .idle }

    private func beginSession() -> UUID? {
        guard !isCapturing else { return nil }
        let id = UUID()
        sessionID = id
        state = .preparing
        return id
    }

    private func finishSession(_ id: UUID) {
        guard sessionID == id else { return }
        closeOverlays()
    }

    // MARK: - Entry points

    func startRegionCapture() {
        startSession(mode: .region)
    }

    func startWindowCapture() {
        startSession(mode: .window)
    }

    func recaptureLastRegion() {
        guard let rect = lastCaptureRect else {
            NSSound.beep()
            return
        }
        guard let id = beginSession() else { return }
        sessionTask = Task {
            defer { finishSession(id) }
            do {
                try Task.checkCancellation()
                guard let content = try await ScreenCaptureService.shared.authorizedContent() else {
                    guard !Task.isCancelled else { return }
                    showPermissionAlert()
                    return
                }
                try Task.checkCancellation()
                let frames = try await ScreenCaptureService.shared.captureAllDisplays(from: content, intersecting: rect)
                try Task.checkCancellation()
                guard let image = Self.stitch(rect: rect, frames: frames) else { return }
                present(image, inScreenRect: rect)
            } catch {
                if !Task.isCancelled { showCaptureError(error) }
            }
        }
    }

    /// Floats an image that came from the pasteboard or a file.
    func presentExternalImage(_ image: NSImage, near point: NSPoint? = nil,
                              sourceURL: URL? = nil) {
        FloatingWindowManager.shared.show(image: image,
                                          near: point ?? NSEvent.mouseLocation,
                                          sourceURL: sourceURL)
    }

    // MARK: - Session

    private func startSession(mode: Mode) {
        guard let id = beginSession() else { return }
        sessionTask = Task {
            defer { if state == .preparing { finishSession(id) } }
            do {
                try Task.checkCancellation()
                guard let content = try await ScreenCaptureService.shared.authorizedContent() else {
                    guard !Task.isCancelled else { return }
                    showPermissionAlert()
                    return
                }
                try Task.checkCancellation()
                let frames = try await ScreenCaptureService.shared.captureAllDisplays(from: content)
                try Task.checkCancellation()
                guard !frames.isEmpty else {
                    showPermissionAlert()
                    return
                }
                frozenFrames = frames
                if mode == .window {
                    capturableWindows = ScreenCaptureService.shared.capturableWindows(from: content)
                }
                state = .selecting
                showOverlays(mode: mode)
                sessionTask = nil
            } catch {
                if !Task.isCancelled { showCaptureError(error) }
            }
        }
    }

    private func showOverlays(mode: Mode) {
        NSApp.activate(ignoringOtherApps: true)
        for frame in frozenFrames {
            let windows = mode == .window
                ? capturableWindows.filter { $0.frame.intersects(frame.display.frame) }
                : []
            let overlay = CaptureOverlayWindow(
                displayFrame: frame,
                mode: mode,
                windows: windows,
                coordinator: self
            )
            overlay.orderFrontRegardless()
            overlayWindows.append(overlay)
        }
        overlayWindows.first?.makeKey()
    }

    // MARK: - Overlay callbacks

    func overlay(_ overlay: CaptureOverlayWindow, didSelect rectInView: CGRect) {
        guard overlayWindows.contains(where: { $0 === overlay }) else { return }
        let globalRect = rectInView.offsetBy(dx: overlay.screenFrame.origin.x,
                                             dy: overlay.screenFrame.origin.y)
        let frames = frozenFrames
        closeOverlays()
        let selectedPixels = ScreenGeometry.pixelRect(forSelection: globalRect,
            inScreenFrame: overlay.screenFrame, imageSize: overlay.imageSize)
        guard selectedPixels.width >= 4, selectedPixels.height >= 4 else { return }
        lastCaptureRect = globalRect
        guard let image = Self.stitch(rect: globalRect, frames: frames) else { return }
        present(image, inScreenRect: globalRect)
    }

    func overlayDidCancel(_ overlay: CaptureOverlayWindow) {
        guard overlayWindows.contains(where: { $0 === overlay }) else { return }
        closeOverlays()
    }

    func overlay(_ overlay: CaptureOverlayWindow, didPick window: SCWindow) {
        guard overlayWindows.contains(where: { $0 === overlay }), let id = sessionID else { return }
        hideOverlays()
        state = .finishing
        let appKitFrame = ScreenGeometry.appKitRect(
            fromCG: window.frame,
            primaryScreenHeight: ScreenGeometry.primaryScreenHeight
        )
        sessionTask = Task {
            defer { finishSession(id) }
            do {
                try Task.checkCancellation()
                let cgImage = try await ScreenCaptureService.shared.captureWindow(window)
                try Task.checkCancellation()
                let image = NSImage(cgImage: cgImage, size: appKitFrame.size)
                present(image, inScreenRect: appKitFrame)
            } catch {
                if !Task.isCancelled { showCaptureError(error) }
            }
        }
    }

    private func closeOverlays() {
        sessionTask?.cancel()
        sessionTask = nil
        sessionID = nil
        state = .idle
        hideOverlays()
    }

    private func hideOverlays() {
        overlayWindows.forEach { $0.orderOut(nil) }
        overlayWindows.removeAll()
        frozenFrames.removeAll()
        capturableWindows.removeAll()
    }

    // MARK: - Output

    private func present(_ image: NSImage, inScreenRect rect: CGRect) {
        // Until the asynchronous save commits, undo-close retains a fallback
        // bitmap. The completion releases it only once the file is usable.
        let url = CaptureHistoryStore.shared.add(image) { url, succeeded in
            FloatingWindowManager.shared.historyWriteCompleted(at: url, succeeded: succeeded)
        }
        FloatingWindowManager.shared.show(image: image, frameInScreen: rect,
                                          sourceURL: url, sourceURLIsPending: url != nil)
        if SettingsStore.shared.autoCopyOnCapture {
            ClipboardService.copy(image)
        }
    }

    /// Crops `rect` (global AppKit) out of the frozen display frames,
    /// stitching across multiple displays if needed. Renders at the highest
    /// pixel scale of the covered displays so the result stays Retina-sharp.
    static func stitch(rect: CGRect, frames: [DisplayFrame]) -> NSImage? {
        stitch(rect: rect, sources: frames.map { ($0.screen.frame, $0.image) })
    }

    /// Display-independent core of `stitch`; `screenFrame` is global AppKit.
    static func stitch(rect: CGRect, sources: [(screenFrame: CGRect, image: CGImage)]) -> NSImage? {
        let covered = sources.filter { frame in
            let i = rect.intersection(frame.screenFrame)
            return !i.isNull && !i.isEmpty
        }
        func scale(_ frame: (screenFrame: CGRect, image: CGImage)) -> CGFloat {
            CGFloat(frame.image.width) / max(frame.screenFrame.width, 1)
        }
        guard let sharpest = covered.max(by: { scale($0) < scale($1) }) else { return nil }
        let maxScale = scale(sharpest)
        let pxW = Int((rect.width * maxScale).rounded(.up))
        let pxH = Int((rect.height * maxScale).rounded(.up))
        guard pxW > 0, pxH > 0,
              let ctx = CGContext.rgba(width: pxW, height: pxH, matching: sharpest.image)
        else { return nil }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: maxScale, y: maxScale)
        for frame in covered {
            let intersection = rect.intersection(frame.screenFrame)
            let cropPixels = ScreenGeometry.pixelRect(
                forSelection: intersection,
                inScreenFrame: frame.screenFrame,
                imageSize: CGSize(width: frame.image.width, height: frame.image.height)
            )
            guard !cropPixels.isEmpty,
                  let crop = frame.image.cropping(to: cropPixels) else { continue }
            ctx.draw(crop, in: CGRect(x: intersection.minX - rect.minX,
                                      y: intersection.minY - rect.minY,
                                      width: intersection.width,
                                      height: intersection.height))
        }
        guard let out = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: out)
        rep.size = rect.size
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - Alerts

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.tr("화면 기록 권한이 필요합니다")
        alert.informativeText = L10n.tr("시스템 설정 → 개인정보 보호 및 보안 → 화면 기록에서 HoldImg를 허용해주세요. 허용 후 다시 시도하면 됩니다.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.tr("설정 열기"))
        alert.addButton(withTitle: L10n.tr("취소"))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showCaptureError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert(error: error)
        alert.messageText = L10n.tr("캡처에 실패했습니다")
        alert.runModal()
    }
}
