#if canImport(UIKit)
import UIKit
import AXCore

public final class AXNoticeCardView: UIView {
    private let titleLabel = UILabel()
    private let badgeLabel = UILabel()
    private let contentLabel = UILabel()
    private let button = UIButton(type: .system)
    private var notice: AXNotice?

    public var onTap: ((AXNotice) -> Void)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = UIColor(white: 1, alpha: 0.06)
        layer.cornerRadius = 14
        layer.masksToBounds = true

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white
        badgeLabel.font = .systemFont(ofSize: 10, weight: .bold)
        badgeLabel.textColor = UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1)
        badgeLabel.layer.borderColor = badgeLabel.textColor.cgColor
        badgeLabel.layer.borderWidth = 1
        badgeLabel.layer.cornerRadius = 4
        badgeLabel.layer.masksToBounds = true
        badgeLabel.textAlignment = .center

        contentLabel.font = .systemFont(ofSize: 12, weight: .regular)
        contentLabel.textColor = UIColor(white: 0.8, alpha: 1)
        contentLabel.numberOfLines = 0

        button.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        button.setTitleColor(UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1), for: .normal)
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)

        let header = UIStackView(arrangedSubviews: [titleLabel, badgeLabel, UIView()])
        header.axis = .horizontal
        header.spacing = 8
        header.alignment = .center

        let stack = UIStackView(arrangedSubviews: [header, contentLabel, button])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        badgeLabel.heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    public func configure(with notice: AXNotice) {
        self.notice = notice
        titleLabel.text = notice.title
        badgeLabel.text = notice.badge
        badgeLabel.isHidden = notice.badge.isEmpty
        contentLabel.text = notice.content
        button.setTitle(notice.button, for: .normal)
        button.isHidden = notice.button.isEmpty
    }

    @objc private func tapped() {
        guard let notice else { return }
        onTap?(notice)
    }
}
#endif
