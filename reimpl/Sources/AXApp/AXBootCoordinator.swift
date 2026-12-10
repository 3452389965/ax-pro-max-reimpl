#if canImport(UIKit)
import Foundation
import AXCore
import AXTransport

/// Launch state machine recovered from the probe path
/// (`FUN_10111ae34` / `FUN_10111b3a8`, status 0/60/65/100).
public enum AXBootPhase: Equatable {
    case idle
    case probing
    case ready
    case denied(String)
    case unavailable(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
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
    private var started = false

    public init(config: AXProtocolConfig, store: AXStore = AXStore()) throws {
        self.store = store
        self.license = try AXLicenseClient(config: config)
        self.noticeClient = try AXNoticeClient(config: config, store: store)
    }

    /// Runs probe once, then pulls the notice card. Failures degrade to a
    /// retryable banner instead of terminating the process; the original
    /// app's failure policy is `[运行时未验证]`.
    public func start() async {
        guard !started else { return }
        started = true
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
            setPhase(.unavailable("授权服务超时（60）"))
        case .transportError:
            setPhase(.unavailable(result.detail.isEmpty ? "授权服务不可用（65）" : result.detail))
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
