#if canImport(UIKit)
import UIKit
import AXCore

public final class AXMenuViewController: UIViewController {
    private let model: AXMenuModel
    private let segmented = UISegmentedControl(items: AXMenuTabDescriptor.defaults.map(\.title))
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let noticeCard = AXNoticeCardView(frame: .zero)
    private var currentPage = 0

    /// Fires after the card button is tapped, with the acknowledged revision.
    public var onNoticeAcknowledged: ((Int) -> Void)?
    /// Fires after any row mutates its stored value.
    public var onItemChanged: ((AXMenuItem) -> Void)?

    public init(model: AXMenuModel = AXMenuModel()) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) {
        self.model = AXMenuModel()
        super.init(coder: coder)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)

        segmented.selectedSegmentIndex = 0
        segmented.addTarget(self, action: #selector(tabChanged), for: .valueChanged)
        segmented.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(segmented)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            scrollView.topAnchor.constraint(equalTo: segmented.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -24)
        ])

        noticeCard.isHidden = true
        noticeCard.onTap = { [weak self] notice in
            guard let self else { return }
            self.noticeCard.isHidden = true
            self.rebuild()
            self.onNoticeAcknowledged?(notice.revision)
        }
        rebuild()
    }

    public func show(notice: AXNotice) {
        noticeCard.configure(with: notice)
        noticeCard.isHidden = false
        if isViewLoaded {
            rebuild()
        }
    }

    @objc private func tabChanged() {
        currentPage = max(0, min(model.pages.count - 1, segmented.selectedSegmentIndex))
        rebuild()
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        if !noticeCard.isHidden {
            stack.addArrangedSubview(noticeCard)
        }
        guard model.pages.indices.contains(currentPage) else { return }
        for section in model.pages[currentPage].sections {
            stack.addArrangedSubview(makeSectionCard(section))
        }
    }

    private func makeSectionCard(_ section: AXMenuSection) -> UIView {
        let card = UIView()
        card.backgroundColor = UIColor(white: 1, alpha: 0.05)
        card.layer.cornerRadius = 14
        card.layer.masksToBounds = true

        let title = UILabel()
        title.text = section.title
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = UIColor(white: 0.65, alpha: 1)

        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 10
        rows.addArrangedSubview(title)
        for item in section.items {
            rows.addArrangedSubview(makeRow(item))
        }

        rows.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            rows.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            rows.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            rows.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
        ])
        return card
    }

    private func makeRow(_ item: AXMenuItem) -> UIView {
        switch item.kind {
        case .toggle:
            let label = makeLabel(item.title)
            let toggle = UISwitch()
            toggle.isOn = model.boolValue(for: item)
            toggle.onTintColor = UIColor(red: 0.35, green: 0.78, blue: 1, alpha: 1)
            toggle.addAction(UIAction { [weak self] _ in
                self?.model.setBool(toggle.isOn, for: item)
                self?.onItemChanged?(item)
            }, for: .valueChanged)
            return row([label, UIView(), toggle])

        case .slider(let min, let max):
            let label = makeLabel(item.title)
            let slider = UISlider()
            slider.minimumValue = Float(min)
            slider.maximumValue = Float(max)
            slider.value = Float(model.value(for: item))
            let value = makeLabel(String(format: "%.2f", model.value(for: item)))
            value.textAlignment = .right
            value.widthAnchor.constraint(equalToConstant: 48).isActive = true
            slider.addAction(UIAction { [weak self] _ in
                let current = Double(slider.value)
                value.text = String(format: "%.2f", current)
                self?.model.setValue(current, for: item)
                self?.onItemChanged?(item)
            }, for: .valueChanged)
            let top = row([label, value])
            let stack = UIStackView(arrangedSubviews: [top, slider])
            stack.axis = .vertical
            stack.spacing = 6
            return stack

        case .segment(let options):
            let label = makeLabel(item.title)
            let control = UISegmentedControl(items: options)
            control.selectedSegmentIndex = max(0, min(options.count - 1, Int(model.value(for: item))))
            control.addAction(UIAction { [weak self] _ in
                self?.model.setValue(Double(control.selectedSegmentIndex), for: item)
                self?.onItemChanged?(item)
            }, for: .valueChanged)
            let stack = UIStackView(arrangedSubviews: [label, control])
            stack.axis = .vertical
            stack.spacing = 6
            return stack

        case .button:
            let button = UIButton(type: .system)
            button.setTitle(item.title, for: .normal)
            button.contentHorizontalAlignment = .left
            button.setTitleColor(UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1), for: .normal)
            return button
        }
    }

    private func row(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        return stack
    }

    private func makeLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = UIColor(white: 0.92, alpha: 1)
        return label
    }
}
#endif
