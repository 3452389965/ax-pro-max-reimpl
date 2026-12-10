#if canImport(UIKit)
import Foundation
import AXCore
import AXTransport

/// Launch state machine recovered from the probe path
/// (`FUN_10111ae34` / `FUN_10111b3a8`, status 0/60/65/100).
public enum AXBootPhase: Equatable {
    case idle
    /// 首启：等待用户输入卡密。原版首屏明文「请输入有效卡密完成激活」
    /// （`__AXTEXT,__ustring`，file off 0x10b342e）。
    case activation
    case probing
    case ready
    /// 服务端不可达但本地已有非空卡密。1.6.0 公益版公告原文：
    /// 「输入任意非空卡密即可激活」，服务端只影响公告与在线校验。
    case offline(String)
    case denied(String)
    case unavailable(String)

    public var isReady: Bool {
        switch self {
        case .ready, .offline: return true
        default: return false
        }
    }
}

@MainActor
public final class AXBootCoordinator {
    public private(set) var phase: AXBootPhase = .idle
    public private(set) var notice: AXNotice?
    public var onPhaseChange: (@MainActor (AXBootPhase) -> Void)?
    public var onNotice: (@MainActor (AXNotice) -> Void)?

    private let license: AXLicenseClient
    private let noticeClient: AXNoticeClient
    private let store: AXStore
    /// 纯本地模式：不发任何网络请求，卡密非空即 ready。
    /// 由 Info.plist 的 `AXLocalOnly` 控制（默认构建为 true）。
    private let localOnly: Bool
    private var started = false

    public init(config: AXProtocolConfig, store: AXStore = AXStore(), localOnly: Bool = false) throws {
        self.store = store
        self.localOnly = localOnly
        self.license = try AXLicenseClient(config: config)
        self.noticeClient = try AXNoticeClient(config: config, store: store)
    }

    /// Runs probe once, then pulls the notice card. Failures degrade to a
    /// retryable banner instead of terminating the process; the original
    /// app's failure policy is `[运行时未验证]`.
    public func start() async {
        guard !started else { return }
        started = true

        guard !cardCode.isEmpty else {
            setPhase(.activation)
            return
        }
        await runProbe()
    }

    /// 卡密入口。原版 1.6.0 为公益版，公告明文写明任意非空卡密即可激活，
    /// 因此这里只校验非空，随后立即走 probe；probe 失败降级为离线态。
    public func activate(card: String) async {
        let trimmed = card.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.set(trimmed, for: .cardCode)
        started = false
        await start()
    }

    public var currentCard: String { cardCode }

    private var cardCode: String {
        (store.string(.cardCode) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runProbe() async {
        if localOnly {
            store.set(AXLicenseStatus.ok.rawValue, for: .licenseStatus)
            store.set(Int(Date().timeIntervalSince1970), for: .licenseReadyAt)
            setPhase(.ready)
            return
        }
        setPhase(.probing)

        let result = await license.probe()
        store.set(result.status.rawValue, for: .licenseStatus)

        switch result.status {
        case .ok:
            store.set(Int(Date().timeIntervalSince1970), for: .licenseReadyAt)
            setPhase(.ready)
            await loadNotice()
        case .denied:
            setPhase(.denied(result.detail.isEmpty ? "授权被拒绝（100）" : result.detail))
        case .timeout:
            setPhase(.offline("授权服务超时（60），离线模式"))
        case .transportError:
            setPhase(.offline(result.detail.isEmpty ? "授权服务不可用（65），离线模式" : result.detail))
        }
    }

    public func retry() async {
        started = false
        await start()
    }

    private func loadNotice() async {
        do {
            let fetched = try await noticeClient.fetch()
            notice = fetched
            if shouldPresent(fetched) {
                onNotice?(fetched)
            }
        } catch {
            if let cached = cachedNotice() {
                notice = cached
                if shouldPresent(cached) {
                    onNotice?(cached)
                }
            }
        }
    }

    /// The launch card stays hidden once its revision has been acknowledged
    /// with the card button. The original binary keys the same state per app
    /// version (`AX.Opus.LaunchNotice.Card.1.6.0`, ref 0x10111d8c8); the exact
    /// value shape is `[静态推断]`, so the reimplementation stores the
    /// acknowledged revision under its own key.
    private func shouldPresent(_ notice: AXNotice) -> Bool {
        notice.revision > store.integer(.noticeDismissed)
    }

    public func acknowledgeNotice(_ revision: Int) {
        store.set(revision, for: .noticeDismissed)
    }

    private func cachedNotice() -> AXNotice? {
        guard let payload = store.string(.noticePayload),
              let decoded = try? AXEnvelopeCodec.decode(AXNoticePayload.self, from: payload) else {
            return nil
        }
        return decoded.notice
    }

    private func setPhase(_ next: AXBootPhase) {
        phase = next
        onPhaseChange?(next)
    }
}
#endif
