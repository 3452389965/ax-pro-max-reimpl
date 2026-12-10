import Foundation
import AXCore

public final class AXNoticeClient {
    private let config: AXProtocolConfig
    private let transport: AXHTTPTransporting
    private let verifier: AXSignatureVerifier
    private let clock: AXClock
    private let store: AXStore?
    private let nonceProvider: AXNonceProvider

    public init(
        config: AXProtocolConfig,
        transport: AXHTTPTransporting? = nil,
        clock: AXClock = AXSystemClock(),
        store: AXStore? = nil,
        nonceProvider: @escaping AXNonceProvider = { AXLicenseClient.makeNonce() }
    ) throws {
        self.config = config
        self.transport = transport ?? AXHTTPTransport(
            requestTimeout: config.noticeRequestTimeout,
            resourceTimeout: config.noticeTimeout
        )
        self.verifier = try AXSignatureVerifier(publicKeyBase64: config.publicKeyBase64)
        self.clock = clock
        self.store = store
        self.nonceProvider = nonceProvider
    }

    public func fetch() async throws -> AXNotice {
        let nonce = nonceProvider()
        guard var components = URLComponents(url: config.noticeURL ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false) else {
            throw AXProtocolError.transport("bad base url")
        }
        components.queryItems = [URLQueryItem(name: "nonce", value: nonce)]
        guard let url = components.url else {
            throw AXProtocolError.transport("bad url")
        }
        let headers = [
            "Accept": "application/json",
            "Cache-Control": "no-cache",
            "X-App-Key": config.appKey,
            "X-Version": config.version,
            "X-Protocol-Version": config.protocolVersion
        ]
        let result = try await transport.get(
            url: url,
            headers: headers,
            requestTimeout: config.noticeRequestTimeout,
            resourceTimeout: config.noticeTimeout
        )
        guard result.response.statusCode == 200 else {
            throw AXProtocolError.http(result.response.statusCode)
        }
        guard result.data.count <= config.maxNoticeBody else {
            throw AXProtocolError.malformedEnvelope("body too large")
        }
        let envelope = try AXEnvelopeCodec.decodeEnvelope(result.data)
        guard envelope.nonce.count == 32, envelope.nonce == nonce else {
            throw AXProtocolError.nonceMismatch
        }
        guard envelope.payload.utf8.count <= config.maxNoticePayload else {
            throw AXProtocolError.malformedEnvelope("payload too large")
        }
        guard envelope.signature.count <= config.maxSignatureCharacters else {
            throw AXProtocolError.malformedEnvelope("signature too large")
        }
        try verifier.verify(
            signatureBase64: envelope.signature,
            message: AXEnvelopeCodec.signedMessage(
                prefix: AXEnvelopeCodec.noticePrefix,
                payload: envelope.payload,
                nonce: envelope.nonce
            )
        )
        let payload = try AXEnvelopeCodec.decode(AXNoticePayload.self, from: envelope.payload)
        guard payload.scope == "ax.ui.notice" else {
            throw AXProtocolError.payload("scope mismatch")
        }
        let now = clock.now().timeIntervalSince1970
        guard abs(now - payload.issuedAt) <= config.noticeWindow else {
            throw AXProtocolError.payload("issued_at outside \(Int(config.noticeWindow))s window")
        }
        if let store {
            let previous = store.integer(.noticeRevision)
            guard payload.notice.revision >= previous else {
                throw AXProtocolError.payload(
                    "stale revision \(payload.notice.revision) < \(previous)"
                )
            }
            store.set(payload.notice.revision, for: .noticeRevision)
            store.set(envelope.payload, for: .noticePayload)
        }
        return payload.notice
    }
}
