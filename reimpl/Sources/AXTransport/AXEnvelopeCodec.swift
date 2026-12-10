import Foundation
import AXCore

public enum AXEnvelopeCodec {
    public static let probePrefix = "AXNET-V1"
    public static let noticePrefix = "AXUI-V1"

    /// "PREFIX\npayload\nnonce" — the exact byte string covered by the signature.
    public static func signedMessage(prefix: String, payload: String, nonce: String) -> Data {
        Data("\(prefix)\n\(payload)\n\(nonce)".utf8)
    }

    public static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = []
        let data = try encoder.encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw AXProtocolError.malformedEnvelope("payload is not UTF-8")
        }
        return string
    }

    public static func decodeEnvelope(_ data: Data) throws -> AXEnvelope {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw AXProtocolError.malformedEnvelope("not a JSON object")
        }
        guard dict.count == 3 else {
            throw AXProtocolError.malformedEnvelope("expected exactly 3 keys, got \(dict.count)")
        }
        guard let nonce = dict["nonce"] as? String,
              let payload = dict["payload"] as? String,
              let signature = dict["signature"] as? String else {
            throw AXProtocolError.malformedEnvelope("missing nonce/payload/signature")
        }
        return AXEnvelope(nonce: nonce, payload: payload, signature: signature)
    }

    public static func payloadObject(_ payload: String) throws -> [String: Any] {
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw AXProtocolError.payloadType("payload is not a JSON object")
        }
        return dict
    }

    public static func decode<T: Decodable>(_ type: T.Type, from payload: String) throws -> T {
        guard let data = payload.data(using: .utf8) else {
            throw AXProtocolError.payloadType("payload is not UTF-8")
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw AXProtocolError.payloadType("decode \(type): \(error)")
        }
    }
}
