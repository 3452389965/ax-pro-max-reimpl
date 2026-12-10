#if canImport(UIKit)
import UIKit
import AXCore

/// Scene wiring: demo window below, transparent HUD window above, boot
/// coordinator driving both. No storyboard is required.
public final class AXSceneDelegate: UIResponder, UIWindowSceneDelegate {
    public var window: UIWindow?
    private var hudWindow: AXHUDHostWindow?
    private var boot: AXBootCoordinator?

    public func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let demo = AXDemoViewController()
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = demo
        window.makeKeyAndVisible()
        self.window = window

        let hud = AXHUDHostWindow(windowScene: windowScene)
        hud.frame = windowScene.coordinateSpace.bounds
        hud.isHidden = false
        hud.layoutIfNeeded()
        self.hudWindow = hud

        demo.onToggleHUD = { [weak hud] in
            hud?.hudViewController.toggleMenu()
        }

        // 跨应用悬浮窗：PiP 内容源必须挂在窗口里的图层上。
        let pip = AXPiPOverlay.shared
        pip.attach(to: hud)
        pip.onToggleMenu = { [weak hud] in
            hud?.hudViewController.toggleMenu()
        }
        demo.onTogglePiP = { enabled in
            AXPiPOverlay.shared.setEnabled(enabled)
        }
        hud.hudViewController.onMenuItemChanged = { item in
            guard item.id == "pip.enabled" else { return }
            let on = AXStore().doubleValue(forKey: item.storageKey) != 0
            AXPiPOverlay.shared.setEnabled(on)
        }
        if AXStore().doubleValue(forKey: "ax.menu.item.pip.enabled") != 0 {
            pip.setEnabled(true)
        }

        demo.onActivate = { [weak self] card in
            guard let self else { return }
            Task { @MainActor in
                await self.boot?.activate(card: card)
            }
        }

        hud.hudViewController.onRetry = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.boot?.retry()
            }
        }

        do {
            let boot = try AXBootCoordinator(config: makeConfig(), localOnly: isLocalOnly)
            self.boot = boot
            boot.onPhaseChange = { [weak hud, weak demo] phase in
                hud?.hudViewController.apply(phase: phase)
                demo?.setActivationVisible(phase == .activation)
            }
            boot.onNotice = { [weak hud] notice in
                hud?.hudViewController.show(notice: notice)
            }
            hud.hudViewController.onNoticeAcknowledged = { [weak self] revision in
                guard let self else { return }
                Task { @MainActor in
                    self.boot?.acknowledgeNotice(revision)
                }
            }
            Task { @MainActor in
                await boot.start()
            }
        } catch {
            hud.hudViewController.apply(phase: .unavailable("协议配置初始化失败：\(error.localizedDescription)"))
        }
    }

    /// Simulator / CI can point at the local mock with:
    ///   AX_MOCK_HOST=127.0.0.1 AX_MOCK_PORT=8765
    ///   AX_MOCK_PUBKEY=<base64 SPKI printed by the mock server>
    private func makeConfig() -> AXProtocolConfig {
        let environment = ProcessInfo.processInfo.environment
        if let host = environment["AX_MOCK_HOST"],
           let key = environment["AX_MOCK_PUBKEY"] {
            let port = Int(environment["AX_MOCK_PORT"] ?? "") ?? 8765
            return .mock(host: host, port: port, publicKeyBase64: key)
        }
        return .original
    }

    /// `AXLocalOnly` 为 true 时启动不触网：卡密非空即进入 ready。
    private var isLocalOnly: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "AXLocalOnly") as? Bool) ?? false
    }
}
#endif
