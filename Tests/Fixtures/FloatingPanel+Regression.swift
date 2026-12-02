
extension FloatingPanel {
    func regressionDetachToolbar() -> CGRect {
        detachPenBar()
        return penBarWindow!.frame
    }
    func regressionIsTopmost(at point: CGPoint) -> Bool { isTopmost(at: point) }
    func regressionHideToolbarWindow() { penBarWindow?.orderOut(nil) }
    func regressionDetachBadge() -> CGRect {
        detachSizeBadge(NSView(), size: CGSize(width: 120, height: 24))
        return sizeBadgeWindow!.frame
    }
}
