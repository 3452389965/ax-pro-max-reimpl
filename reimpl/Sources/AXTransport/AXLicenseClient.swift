import Foundation
import AXCore

public typealias AXNonceProvider = () -> String

public final class AXLicenseClient {
    private let config: AXProtocolConfig
    private let transport: AXHTTPTransporting
    private let verifier: AXSignatureVerifier
    private let clock: AXClock
    private let nonceProvider: AXNonceProvider

    public init(
        config: AXProtocolConfig,
        transport: AXHTTPTransporting? = nil,
        clock: AXClock = AXSystemClock(),
        nonceProvider: @escaping AXNonceProvider = { AXLicenseClient.makeNonce() }
    ) throws {
        self.config = config
        self.transport = transport ?? AXHTTPTransport(
            requestTimeout: config.probeRequestTimeout,
            resourceTimeout: config.probeResourceTimeout
        )
        self.verifier = try AXSignatureVerifier(publicKeyBase64: config.publicKeyBase64)
        self.clock = clock
        self.nonceProvider = nonceProvider
    }

    public static func makeNonce() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }

    public func probe() async -> AXProbeResult {
        let nonce = nonceProvider()
        guard var components = URLComponents(url: config.probeURL ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: false) else {
            return AXProbeResult(status: .transportError, detail: "bad base url")
        }
        components.queryItems = [
            URLQueryItem(name: "app_key", value: config.appKey),
            URLQueryItem(name: "nonce", value: nonce)
        ]
        guard let url = components.url else {
            return AXProbeResult(status: .transportError, detail: "bad url")
        }

        let headers = [
            "Accept": "application/json",
            "Cache-Control": "no-cache",
            "X-App-Key": config.appKey,
            "X-Version": config.version,
            "X-Protocol-Version": config.protocolVersion,
            "User-Agent": "Tips/1 CFNetwork/1496.0.7 Darwin/23.5.0"
        ]

        do {
            let result = try await withTimeout(seconds: config.probeTimeout) {
                try await self.transport.get(
                    url: url,
                    headers: headers,
                    requestTimeout: self.config.probeRequestTimeout,
                    resourceTimeout: self.config.probeResourceTimeout
                )
            }
            guard result.response.statusCode == 200 else {
                return AXProbeResult(status: .transportError, detail: "http \(result.response.statusCode)")
            }
            guard result.data.count <= config.maxProbeBody else {
                return AXProbeResult(status: .transportError, detail: "body too large")
            }
            return try validate(data: result.data, nonce: nonce)
        } catch let error as AXProtocolError {
            return AXProbeResult(status: error.status, detail: error.description)
        } catch {
            return AXProbeResult(status: .transportError, detail: error.localizedDescription)
        }
    }

    private func validate(data: Data, nonce: String) throws -> AXProbeResult {
        let envelope = try AXEnvelopeCodec.decodeEnvelope(data)
        guard envelope.nonce.count == 32 else {
            throw AXProtocolError.malformedEnvelope("nonce must be 32 chars")
        }
        guard envelope.nonce == nonce else {
            throw AXProtocolError.nonceMismatch
        }
        guard envelope.payload.utf8.count <= config.maxProbePayload else {
            throw AXProtocolError.malformedEnvelope("payload too large")
        }
        guard envelope.signature.count <= config.maxSignatureCharacters else {
            throw AXProtocolError.malformedEnvelope("signature too large")
        }
        let message = AXEnvelopeCodec.signedMessage(
            prefix: AXEnvelopeCodec.probePrefix,
            payload: envelope.payload,
            nonce: envelope.nonce
        )
        try verifier.verify(signatureBase64: envelope.signature, message: message)

        let object = try AXEnvelopeCodec.payloadObject(envelope.payload)
        guard object.count == 5 else {
            throw AXProtocolError.payloadType("expected exactly 5 keys, got \(object.count)")
        }
        guard object["schema"] is NSNumber else {
            throw AXProtocolError.payloadType("schema must be an integer")
        }
        let payload = try AXEnvelopeCodec.decode(AXProbePayload.self, from: envelope.payload)
        guard payload.scope == "ax.transport.probe" else {
            throw AXProtocolError.payload("scope mismatch")
        }
        guard payload.appKey == config.appKey else {
            throw AXProtocolError.payload("app_key mismatch")
        }
        let now = clock.now().timeIntervalSince1970
        guard abs(now - payload.issuedAt) <= config.probeWindow else {
            throw AXProtocolError.payload("issued_at outside \(Int(config.probeWindow))s window")
        }
        return AXProbeResult(
            status: payload.ready ? .ok : .denied,
            ready: payload.ready,
            payload: payload,
            detail: payload.ready ? "" : "ready=false"
        )
    }

    private func withTimeout<T>(seconds: TimeInterval, operation: @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw AXProtocolError.timedOut
            }
            guard let first = try await group.next() else {
                throw AXProtocolError.timedOut
            }
            group.cancelAll()
            return first
        }
    }
}
