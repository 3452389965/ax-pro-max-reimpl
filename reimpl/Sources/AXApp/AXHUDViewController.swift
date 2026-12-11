#if canImport(UIKit)
import UIKit
import QuartzCore
import AXCore
import AXMenu
import AXHUD

private final class AXHUDDisplayLinkProxy: NSObject {
    weak var target: AXHUDCanvasView?

    @objc func tick() {
        target?.setNeedsLayout()
    }
}

/// HUD canvas: six drawing primitives rendered into a pooled CoreAnimation
/// layer tree. Touch handling stays on the controller, the canvas never
/// receives events.
final class AXHUDCanvasView: UIView {
    private let renderer = AXHUDRenderer()
    private let linkProxy = AXHUDDisplayLinkProxy()
    private var displayLink: CADisplayLink?

    override class var layerClass: AnyClass { CALayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(renderer.rootLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(renderer.rootLayer)
    }

    deinit {
        stopDisplayLink()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else {
            startDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderer.beginFrame(bounds: bounds, scale: max(1, contentScaleFactor))
        drawReferenceOverlay()
        renderer.endFrame()
    }

    private func drawReferenceOverlay() {
        #if DEBUG
        guard bounds.width > 0, bounds.height > 0 else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let tint = UIColor(red: 0.35, green: 0.78, blue: 1, alpha: 0.55)
        let box = CGRect(x: center.x - 46, y: center.y - 46, width: 92, height: 92)
        renderer.strokeRect(box, color: tint.withAlphaComponent(0.32), width: 1, cornerRadius: 6)
        renderer.line(
            from: CGPoint(x: center.x - 18, y: center.y),
            to: CGPoint(x: center.x + 18, y: center.y),
            color: tint,
            width: 1
        )
        renderer.line(
            from: CGPoint(x: center.x, y: center.y - 18),
            to: CGPoint(x: center.x, y: center.y + 18),
            color: tint,
            width: 1
        )
        let topInset = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
        renderer.text(
            "AX HUD · REIMPL",
            at: CGPoint(x: 16, y: max(14, topInset + 4)),
            fontSize: 11,
            color: UIColor(white: 1, alpha: 0.35)
        )
        #endif
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        linkProxy.target = self
        let link = CADisplayLink(target: linkProxy, selector: #selector(AXHUDDisplayLinkProxy.tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

/// Retryable launch banner shown when probe returns 60 / 65 / 100.
final class AXStatusBannerView: UIView {
    let label = UILabel()
    let retry = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.96)
        layer.cornerRadius = 14
        layer.masksToBounds = true
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1, alpha: 0.10).cgColor

        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.textColor = UIColor(white: 0.92, alpha: 1)
        addSubview(label)

        retry.setTitle("重试", for: .normal)
        retry.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        retry.setTitleColor(UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1), for: .normal)
        retry.backgroundColor = UIColor(white: 1, alpha: 0.06)
        retry.layer.cornerRadius = 8
        addSubview(retry)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = 14
        let buttonHeight: CGFloat = retry.isHidden ? 0 : 32
        let gap: CGFloat = retry.isHidden ? 0 : 8
        label.frame = CGRect(
            x: inset,
            y: 12,
            width: max(0, bounds.width - inset * 2),
            height: max(0, bounds.height - 24 - buttonHeight - gap)
        )
        retry.frame = CGRect(
            x: inset,
            y: bounds.height - 12 - buttonHeight,
            width: max(0, bounds.width - inset * 2),
            height: buttonHeight
        )
    }
}

/// Hosts the HUD canvas, the menu and the compact launcher. The controller
/// owns the geometry state; the window only asks `isInteractive(at:)`.
public final class AXHUDViewController: UIViewController {
    private let canvas = AXHUDCanvasView(frame: .zero)
    private let menuContainer = UIView()
    private let menuViewController = AXMenuViewController()
    private let compactButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let statusBanner = AXStatusBannerView(frame: .zero)
    private let captureShield = AXCaptureShield(frame: .zero)

    private var geometry = AXHUDGeometry(screenBounds: .zero)
    private var menuVisible = false
    private var compact = false
    private var phase: AXBootPhase = .idle
    /// 用户拖过的球位置；nil 表示用默认的右下角锚点。
    private var ballAnchorOverride: CGPoint?

    public var onRetry: (() -> Void)?
    public var onNoticeAcknowledged: ((Int) -> Void)?
    public var onMenuItemChanged: ((AXMenuItem) -> Void)?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        setupCanvas()
        setupMenu()
        setupCompactButton()
        setupStatusBanner()
        applyBallPreferences()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutHUD()
    }

    // MARK: - Public state

    public func apply(phase: AXBootPhase) {
        loadViewIfNeeded()
        self.phase = phase
        switch phase {
        case .ready:
            statusBanner.isHidden = true
            setMenuVisible(true, compact: false)
        case .offline:
            // 服务端不可达不影响菜单可用性：原版离线时同样出 HUD。
            statusBanner.isHidden = true
            setMenuVisible(true, compact: true)
        case .activation:
            showStatus("请输入有效卡密完成激活", retry: false)
            setMenuVisible(false, compact: false)
        case .probing:
            showStatus("正在校验授权…", retry: false)
            setMenuVisible(false, compact: false)
        case .denied(let reason):
            showStatus("授权被拒绝\n\(reason)", retry: true)
            setMenuVisible(false, compact: false)
        case .unavailable(let reason):
            showStatus("授权服务不可用\n\(reason)", retry: true)
            setMenuVisible(false, compact: false)
        case .idle:
            statusBanner.isHidden = true
            setMenuVisible(false, compact: false)
        }
    }

    public func show(notice: AXNotice) {
        menuViewController.show(notice: notice)
    }

    public func toggleMenu() {
        loadViewIfNeeded()
        guard phase.isReady else { return }
        if menuVisible && !compact {
            setMenuVisible(true, compact: true)
        } else {
            setMenuVisible(true, compact: false)
        }
    }

    /// 悬浮球几何：菜单里的「球体直径 / 不透明度」直接改 compact 球的
    /// 尺寸与 alpha。原版悬浮球即这一形态（无播放控件、无画中画外框）。
    public func applyBallPreferences() {
        loadViewIfNeeded()
        let store = AXStore()
        let sizeKey = "ax.menu.item.ball.size"
        let alphaKey = "ax.menu.item.ball.alpha"
        let size = store.hasValue(forKey: sizeKey) ? store.doubleValue(forKey: sizeKey) : 54
        let alpha = store.hasValue(forKey: alphaKey) ? store.doubleValue(forKey: alphaKey) : 0.96
        let clamped = CGFloat(max(40, min(80, size)))
        geometry.compactSize = CGSize(width: clamped, height: clamped)
        compactButton.alpha = CGFloat(max(0.3, min(1.0, alpha)))
        layoutHUD()
    }

    /// Touch pass-through test used by `AXHUDHostWindow.hitTest`.
    public func isInteractive(at point: CGPoint) -> Bool {
        if !captureShield.isHidden {
            return false
        }
        if !statusBanner.isHidden && statusBanner.frame.contains(point) {
            return true
        }
        guard menuVisible else { return false }
        if compact {
            return compactButton.frame.contains(point)
        }
        return menuContainer.frame.contains(point)
    }

    // MARK: - Setup

    private func setupCanvas() {
        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func setupMenu() {
        menuContainer.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 0.98)
        menuContainer.layer.cornerRadius = 18
        menuContainer.layer.masksToBounds = true
        menuContainer.layer.borderWidth = 1
        menuContainer.layer.borderColor = UIColor(white: 1, alpha: 0.10).cgColor
        menuContainer.isHidden = true
        view.addSubview(menuContainer)

        addChild(menuViewController)
        menuViewController.onNoticeAcknowledged = { [weak self] revision in
            self?.onNoticeAcknowledged?(revision)
        }
        menuViewController.onItemChanged = { [weak self] item in
            self?.onMenuItemChanged?(item)
        }
        menuContainer.addSubview(menuViewController.view)
        menuViewController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            menuViewController.view.leadingAnchor.constraint(equalTo: menuContainer.leadingAnchor),
            menuViewController.view.trailingAnchor.constraint(equalTo: menuContainer.trailingAnchor),
            menuViewController.view.topAnchor.constraint(equalTo: menuContainer.topAnchor),
            menuViewController.view.bottomAnchor.constraint(equalTo: menuContainer.bottomAnchor)
        ])
        menuViewController.didMove(toParent: self)

        closeButton.setTitle("收起", for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 11, weight: .semibold)
        closeButton.setTitleColor(UIColor(white: 0.85, alpha: 1), for: .normal)
        closeButton.backgroundColor = UIColor(white: 1, alpha: 0.08)
        closeButton.layer.cornerRadius = 12
        closeButton.addTarget(self, action: #selector(collapseMenu), for: .touchUpInside)
        menuContainer.addSubview(closeButton)
    }

    private func setupCompactButton() {
        compactButton.setTitle("AX", for: .normal)
        compactButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .heavy)
        compactButton.setTitleColor(UIColor(red: 0.55, green: 0.86, blue: 1, alpha: 1), for: .normal)
        compactButton.backgroundColor = UIColor(red: 0.10, green: 0.13, blue: 0.19, alpha: 0.96)
        compactButton.layer.borderWidth = 1
        compactButton.layer.borderColor = UIColor(red: 0.35, green: 0.78, blue: 1, alpha: 0.45).cgColor
        compactButton.layer.cornerRadius = 28
        compactButton.isHidden = true
        compactButton.addTarget(self, action: #selector(expandMenu), for: .touchUpInside)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragBall(_:)))
        pan.maximumNumberOfTouches = 1
        compactButton.addGestureRecognizer(pan)
        view.addSubview(compactButton)
    }

    private func setupStatusBanner() {
        statusBanner.isHidden = true
        statusBanner.retry.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
        view.addSubview(statusBanner)

        view.addSubview(captureShield)
    }

    // MARK: - Layout

    private func layoutHUD() {
        geometry.screenBounds = view.bounds
        geometry.safeInsets = view.safeAreaInsets
        let defaultAnchor = CGPoint(
            x: view.bounds.maxX - geometry.compactSize.width - 16 - view.safeAreaInsets.right,
            y: view.bounds.maxY - geometry.compactSize.height - 72 - view.safeAreaInsets.bottom
        )
        geometry.compactAnchor = ballAnchorOverride.map(clampedBallAnchor) ?? defaultAnchor
        geometry.mode = compact ? .compact : .full

        canvas.frame = view.bounds
        captureShield.frame = view.bounds
        menuContainer.frame = geometry.menuRect
        compactButton.frame = CGRect(origin: geometry.compactAnchor, size: geometry.compactSize)
        compactButton.layer.cornerRadius = geometry.compactSize.width / 2

        closeButton.frame = CGRect(
            x: max(12, menuContainer.bounds.width - 68),
            y: max(12, menuContainer.bounds.height - 42),
            width: 56,
            height: 28
        )

        if !statusBanner.isHidden {
            let width = min(max(280, view.bounds.width - 32), 380)
            let height: CGFloat = 118
            statusBanner.frame = CGRect(
                x: (view.bounds.width - width) / 2,
                y: view.safeAreaInsets.top + 28,
                width: width,
                height: height
            )
            statusBanner.setNeedsLayout()
        }
    }

    private func setMenuVisible(_ visible: Bool, compact: Bool) {
        menuVisible = visible
        self.compact = compact
        menuContainer.isHidden = !visible || compact
        compactButton.isHidden = !(visible && compact)
        layoutHUD()
    }

    private func showStatus(_ text: String, retry: Bool) {
        statusBanner.label.text = text
        statusBanner.retry.isHidden = !retry
        statusBanner.isHidden = false
        statusBanner.setNeedsLayout()
    }

    // MARK: - Actions

    @objc private func expandMenu() {
        setMenuVisible(true, compact: false)
    }

    @objc private func collapseMenu() {
        setMenuVisible(true, compact: true)
    }

    @objc private func retryTapped() {
        onRetry?()
    }

    /// 把球位置夹在安全区内，避免拖到刘海/圆角/底条下面找不回来。
    private func clampedBallAnchor(_ anchor: CGPoint) -> CGPoint {
        let size = geometry.compactSize
        let minX = view.safeAreaInsets.left + 6
        let maxX = max(minX, view.bounds.maxX - size.width - 6 - view.safeAreaInsets.right)
        let minY = view.safeAreaInsets.top + 6
        let maxY = max(minY, view.bounds.maxY - size.height - 6 - view.safeAreaInsets.bottom)
        return CGPoint(x: min(max(minX, anchor.x), maxX), y: min(max(minY, anchor.y), maxY))
    }

    /// 悬浮球拖动。原版的球是可拖的；点按仍然走 `expandMenu`。
    @objc private func dragBall(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: view)
        pan.setTranslation(.zero, in: view)
        let base = ballAnchorOverride ?? geometry.compactAnchor
        ballAnchorOverride = clampedBallAnchor(CGPoint(x: base.x + delta.x, y: base.y + delta.y))
        layoutHUD()
    }
}
#endif
