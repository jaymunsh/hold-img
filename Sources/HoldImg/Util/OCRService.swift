import AppKit
import Vision

/// Vision work stays off-main; only image extraction and clipboard writes
/// run on main. OCR participates in the same copy ordering as image copies.
@MainActor
enum OCRService {
    static func copyText(from image: NSImage, to pasteboard: NSPasteboard = .general) async -> Bool {
        guard let cg = image.cgImageRef else { return false }
        let writeRequest = ClipboardService.beginWrite(to: pasteboard)
        let text = await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ko-KR", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            guard (try? handler.perform([request])) != nil else { return "" }
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
        let objects: [NSPasteboardWriting] = text.isEmpty ? [] : [text as NSString]
        return ClipboardService.finishWrite(writeRequest, to: pasteboard, objects: objects)
    }
}
