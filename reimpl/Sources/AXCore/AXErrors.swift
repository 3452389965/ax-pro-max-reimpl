import Foundation

public enum AXProtocolError: Error, Equatable, CustomStringConvertible {
    case malformedEnvelope(String)
    case nonceMismatch
    case badSignature
    case payloadType(String)
    case payload(String)
    case denied
    case http(Int)
    case timedOut
    case transport(String)
    case key(String)

    public var status: AXLicenseStatus {
        switch self {
        case .timedOut:
            return .timeout
        case .malformedEnvelope, .payloadType, .http, .transport, .key:
            return .transportError
        case .nonceMismatch, .badSignature, .payload, .denied:
            return .denied
        }
    }

    public var description: String {
        switch self {
        case .malformedEnvelope(let reason): return "malformed envelope: \(reason)"
        case .nonceMismatch: return "nonce mismatch"
        case .badSignature: return "signature verification failed"
        case .payloadType(let reason): return "payload type rejected: \(reason)"
        case .payload(let reason): return "payload rejected: \(reason)"
        case .denied: return "denied"
        case .http(let code): return "http \(code)"
        case .timedOut: return "timeout"
        case .transport(let reason): return "transport: \(reason)"
        case .key(let reason): return "key: \(reason)"
        }
    }
}
