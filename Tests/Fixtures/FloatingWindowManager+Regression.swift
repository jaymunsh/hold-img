
extension FloatingWindowManager {
    func regressionClosedBitmapCount() -> Int { closedStack.compactMap(\.image).count }
}
