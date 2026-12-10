#if canImport(UIKit)
import UIKit

/// Stand-in for the host app underneath the HUD window. It proves that
/// touches outside the menu still reach the lower window.
public final class AXDemoViewController: UIViewController {
    public var onToggleHUD: (() -> Void)?

    private let gradient = CAGradientLayer()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let toggleButton = UIButton(type: .system)

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1)

        gradient.colors = [
            UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1).cgColor,
            UIColor(red: 0.02, green: 0.10, blue: 0.14, alpha: 1).cgColor,
            UIColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1).cgColor
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        view.layer.insertSublayer(gradient, at: 0)

        titleLabel.text = "AX Pro Max"
        titleLabel.font = .systemFont(ofSize: 34, weight: .heavy)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center

        subtitleLabel.text = "功能复刻 · HUD 宿主演示"
        subtitleLabel.font = .systemFont(ofSize: 14, weight: .medium)
        subtitleLabel.textColor = UIColor(white: 0.68, alpha: 1)
        subtitleLabel.textAlignment = .center

        toggleButton.setTitle("切换 HUD 菜单", for: .normal)
        toggleButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        toggleButton.setTitleColor(UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1), for: .normal)
        toggleButton.backgroundColor = UIColor(white: 1, alpha: 0.08)
        toggleButton.layer.cornerRadius = 12
        toggleButton.addTarget(self, action: #selector(toggleTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, toggleButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            toggleButton.widthAnchor.constraint(equalToConstant: 180),
            toggleButton.heightAnchor.constraint(equalToConstant: 42)
        ])
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        gradient.frame = view.bounds
    }

    @objc private func toggleTapped() {
        onToggleHUD?()
    }
}
#endif
