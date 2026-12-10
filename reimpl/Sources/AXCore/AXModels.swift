import Foundation

/// Status values written by the original probe path (FUN_10111ae34 / FUN_10111b3a8).
public enum AXLicenseStatus: Int, Codable, Equatable, Sendable {
    case ok = 0
    case timeout = 60
    case transportError = 65
    case denied = 100
}

/// Outer envelope shared by probe / notice / KV.
public struct AXEnvelope: Codable, Sendable {
    public let nonce: String
    public let payload: String
    public let signature: String

    public init(nonce: String, payload: String, signature: String) {
        self.nonce = nonce
        self.payload = payload
        self.signature = signature
    }
}

public struct AXProbePayload: Codable, Sendable {
    public let schema: Int
    public let scope: String
    public let appKey: String
    public let ready: Bool
    public let issuedAt: Double

    enum CodingKeys: String, CodingKey {
        case schema
        case scope
        case appKey = "app_key"
        case ready
        case issuedAt = "issued_at"
    }

    public init(schema: Int = 1, scope: String, appKey: String, ready: Bool, issuedAt: Double) {
        self.schema = schema
        self.scope = scope
        self.appKey = appKey
        self.ready = ready
        self.issuedAt = issuedAt
    }

    /// The original reads `ready` through `NSNumber.boolValue`, so numeric
    /// 0/1 is accepted in addition to JSON booleans.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = try container.decode(Int.self, forKey: .schema)
        scope = try container.decode(String.self, forKey: .scope)
        appKey = try container.decode(String.self, forKey: .appKey)
        if let boolean = try? container.decode(Bool.self, forKey: .ready) {
            ready = boolean
        } else if let number = try? container.decode(Int.self, forKey: .ready) {
            ready = number != 0
        } else {
            throw AXProtocolError.payloadType("ready must be boolean")
        }
        issuedAt = try container.decode(Double.self, forKey: .issuedAt)
    }
}

public struct AXNotice: Codable, Equatable, Sendable {
    public let revision: Int
    public let title: String
    public let badge: String
    public let content: String
    public let button: String

    public init(revision: Int, title: String, badge: String, content: String, button: String) {
        self.revision = revision
        self.title = title
        self.badge = badge
        self.content = content
        self.button = button
    }

    enum CodingKeys: String, CodingKey {
        case revision
        case title
        case badge
        case content
        case button
    }

    /// The original validator treats the five notice fields as optional
    /// (`FUN_10111f4e8`, partially reversed); missing fields fall back to
    /// zero / empty strings instead of failing the whole envelope.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        badge = try container.decodeIfPresent(String.self, forKey: .badge) ?? ""
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        button = try container.decodeIfPresent(String.self, forKey: .button) ?? ""
    }
}

public struct AXNoticePayload: Codable, Sendable {
    public let schema: Int
    public let scope: String
    public let issuedAt: Double
    public let notice: AXNotice

    enum CodingKeys: String, CodingKey {
        case schema
        case scope
        case issuedAt = "issued_at"
        case notice
    }
}

public struct AXProbeResult: Sendable {
    public let status: AXLicenseStatus
    public let ready: Bool
    public let payload: AXProbePayload?
    public let detail: String

    public init(status: AXLicenseStatus, ready: Bool = false, payload: AXProbePayload? = nil, detail: String = "") {
        self.status = status
        self.ready = ready
        self.payload = payload
        self.detail = detail
    }
}

public struct AXMenuTabDescriptor: Equatable, Sendable {
    public let identifier: String
    public let title: String
    public let symbol: String

    public init(identifier: String, title: String, symbol: String) {
        self.identifier = identifier
        self.title = title
        self.symbol = symbol
    }

    /// Seven tabs observed in the menu controller (BYG6trFgTr5X) string table.
    public static let defaults: [AXMenuTabDescriptor] = [
        .init(identifier: "main", title: "主要功能", symbol: "switch.2"),
        .init(identifier: "skill", title: "技能", symbol: "bolt.fill"),
        .init(identifier: "camera", title: "相机", symbol: "camera"),
        .init(identifier: "assist", title: "辅助", symbol: "hand.point.up.left"),
        .init(identifier: "gear", title: "装备", symbol: "shippingbox"),
        .init(identifier: "custom", title: "自定义", symbol: "slider.horizontal.3"),
        .init(identifier: "info", title: "信息", symbol: "info.circle")
    ]
}
