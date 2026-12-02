
extension CaptureCoordinator {
    func regressionDuplicateStart() -> Bool {
        startRegionCapture()
        let inFlight = isCapturing
        startWindowCapture()
        // Cancellation must work even before an overlay exists.
        closeOverlays()
        return inFlight
    }
}
