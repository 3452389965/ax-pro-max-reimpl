#if canImport(UIKit)
import UIKit

/// Full-screen vs compact (floating button) geometry with debounced transitions.
public struct AXHUDGeometry {
    public enum Mode: Equatable {
        case full
        case compact
    }

    public var mode: Mode = .full
    public var screenBounds: CGRect
    public var safeInsets: UIEdgeInsets
    public var compactAnchor: CGPoint
    public var compactSize: CGSize

    private var generation: UInt64 = 0
    private var activeTransitions: Set<UInt64> = []

    public init(
        screenBounds: CGRect,
        safeInsets: UIEdgeInsets = .zero,
        compactAnchor: CGPoint = .zero,
        compactSize: CGSize = CGSize(width: 56, height: 56)
    ) {
        self.screenBounds = screenBounds
        self.safeInsets = safeInsets
        self.compactAnchor = compactAnchor
        self.compactSize = compactSize
    }

    public var surfaceBounds: CGRect {
        switch mode {
        case .full:
            return screenBounds
        case .compact:
            return CGRect(origin: compactAnchor, size: compactSize)
        }
    }

    /// Interactive area of the menu. Outside this rect touches pass through.
    public var menuRect: CGRect {
        switch mode {
        case .full:
            let inset = UIEdgeInsets(top: safeInsets.top + 8, left: 12, bottom: safeInsets.bottom + 8, right: 12)
            return screenBounds.inset(by: inset)
        case .compact:
            return CGRect(origin: compactAnchor, size: compactSize)
        }
    }

    public func contains(_ point: CGPoint) -> Bool {
        menuRect.contains(point)
    }

    public mutating func beginTransition() -> UInt64 {
        generation &+= 1
        activeTransitions.insert(generation)
        return generation
    }

    public mutating func endTransition(token: UInt64) {
        activeTransitions.remove(token)
    }

    public var isTransitioning: Bool {
        !activeTransitions.isEmpty
    }
}
#endif
