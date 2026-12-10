#if canImport(UIKit)
import UIKit

public enum AXHUDTouchPhase {
    case began
    case moved
    case ended
    case cancelled
}

/// Menu-only hit testing plus synthetic pointer lifecycles.
public final class AXHUDTouchRouter {
    public var menuRect: CGRect = .zero
    public var onSyntheticTouch: ((UInt64, CGPoint, AXHUDTouchPhase) -> Void)?

    private var activePointers: Set<UInt64> = []

    public init(menuRect: CGRect = .zero) {
        self.menuRect = menuRect
    }

    public func shouldReceive(_ point: CGPoint) -> Bool {
        menuRect.contains(point)
    }

    @discardableResult
    public func begin(pointerID: UInt64, at point: CGPoint) -> Bool {
        guard shouldReceive(point) else { return false }
        activePointers.insert(pointerID)
        onSyntheticTouch?(pointerID, point, .began)
        return true
    }

    public func move(pointerID: UInt64, to point: CGPoint) {
        guard activePointers.contains(pointerID) else { return }
        onSyntheticTouch?(pointerID, point, .moved)
    }

    public func end(pointerID: UInt64, at point: CGPoint) {
        guard activePointers.remove(pointerID) != nil else { return }
        onSyntheticTouch?(pointerID, point, .ended)
    }

    public func cancel(pointerID: UInt64, at point: CGPoint) {
        guard activePointers.remove(pointerID) != nil else { return }
        onSyntheticTouch?(pointerID, point, .cancelled)
    }

    public var activePointerCount: Int { activePointers.count }
}
#endif
