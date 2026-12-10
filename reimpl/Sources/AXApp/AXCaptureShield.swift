#if canImport(UIKit)
import UIKit

/// Opaque full-screen shield shown while `UIScreen.isCaptured` is true.
/// This is detection + concealment only; it does not try to defeat capture.
public final class AXCaptureShield: UIView {
    private let label = UILabel()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        backgroundColor = UIColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1)
        isUserInteractionEnabled = false

        label.text = "屏幕录制中，内容已隐藏"
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = UIColor(white: 0.70, alpha: 1)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(captureStateChanged),
            name: UIScreen.capturedDidChangeNotification,
            object: nil
        )
        refresh()
    }

    @objc private func captureStateChanged() {
        refresh()
    }

    public func refresh() {
        isHidden = !UIScreen.main.isCaptured
    }
}
#endif
