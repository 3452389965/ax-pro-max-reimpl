#if canImport(UIKit)
import UIKit

/// Transparent overlay window. Only the menu / banner rect receives touches;
/// every other point returns nil from `hitTest` so the event falls through to
/// the window below (the demo content or the host app).
public final class AXHUDHostWindow: UIWindow {
    public let hudViewController = AXHUDViewController()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    public override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        windowLevel = .normal + 1
        backgroundColor = .clear
        isOpaque = false
        rootViewController = hudViewController
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard hudViewController.isInteractive(at: point) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}
#endif
