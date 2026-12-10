import Foundation

/// Protocol constants recovered from AX Pro Max 1.6.0 (see PROTOCOL.md).
public struct AXProtocolConfig {
    public var scheme: String
    public var host: String
    public var port: Int
    public var appKey: String
    public var version: String
    public var protocolVersion: String
    /// Base64 of the DER public key used to verify responses. Both
    /// SubjectPublicKeyInfo and PKCS#1 RSAPublicKey are accepted; the 1.6.0
    /// sample embeds the 270-byte PKCS#1 form.
    public var publicKeyBase64: String

    public var probeTimeout: TimeInterval
    public var probeRequestTimeout: TimeInterval
    public var probeResourceTimeout: TimeInterval
    public var noticeRequestTimeout: TimeInterval
    public var noticeTimeout: TimeInterval
    public var probeWindow: TimeInterval
    public var noticeWindow: TimeInterval

    public var maxProbeBody: Int
    public var maxProbePayload: Int
    public var maxNoticeBody: Int
    public var maxNoticePayload: Int
    public var maxSignatureCharacters: Int

    public init(
        scheme: String = "https",
        host: String,
        port: Int = 443,
        appKey: String,
        version: String = "1.4.1",
        protocolVersion: String = "3",
        publicKeyBase64: String,
        probeTimeout: TimeInterval = 4,
        probeRequestTimeout: TimeInterval = 3,
        probeResourceTimeout: TimeInterval = 4,
        noticeRequestTimeout: TimeInterval = 4,
        noticeTimeout: TimeInterval = 5,
        probeWindow: TimeInterval = 120,
        noticeWindow: TimeInterval = 300,
        maxProbeBody: Int = 0x2000,
        maxProbePayload: Int = 0x1000,
        maxNoticeBody: Int = 0x8000,
        maxNoticePayload: Int = 0x6000,
        maxSignatureCharacters: Int = 0x400
    ) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.appKey = appKey
        self.version = version
        self.protocolVersion = protocolVersion
        self.publicKeyBase64 = publicKeyBase64
        self.probeTimeout = probeTimeout
        self.probeRequestTimeout = probeRequestTimeout
        self.probeResourceTimeout = probeResourceTimeout
        self.noticeRequestTimeout = noticeRequestTimeout
        self.noticeTimeout = noticeTimeout
        self.probeWindow = probeWindow
        self.noticeWindow = noticeWindow
        self.maxProbeBody = maxProbeBody
        self.maxProbePayload = maxProbePayload
        self.maxNoticeBody = maxNoticeBody
        self.maxNoticePayload = maxNoticePayload
        self.maxSignatureCharacters = maxSignatureCharacters
    }

    /// Values observed in the 1.6.0 binary. The embedded key belongs to the
    /// original vendor; replace it with your own when running against a mock.
    public static let original = AXProtocolConfig(
        host: "spacex.xiaoyu.blog",
        port: 443,
        appKey: "ak_opus_card_152_20261101",
        version: "1.4.1",
        protocolVersion: "3",
        publicKeyBase64: "MIIBCgKCAQEA4ER3NIDBhc2HT2Ts4LkA959xUktn7bGL8wOJZBhXkHXQ12Bzivf6SVX34o+vSGep0sZDy9/VsQRW/8FsNn4cyb/fnJ4GKVIx2lf8joYsLeCwC8BjTIcxNpluSAEJbJEfZc/h0LDcaEuIBpoPcxaA6BHQSjs1w1ncrl2M3IM80o2wd3xabULQAhRrJIguJ70SpWivL3uEQ5JxWj3D2w3O1lRt5wZHZ8nw6De2txfDO2fUCSHwqem0CAnI12wq2wz/yTjn3UbgbU2kvCmD7FnySAtvd1GOTgmt9ROdqvb0Sew74rTqch+cIwq0ca3vn3ZFyS+aKlZJ/oggRcpQ390p3QIDAQAB"
    )

    public var probeURL: URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        components.path = "/api/v1/client/probe"
        return components.url
    }

    public var noticeURL: URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        components.path = "/api/v1/client/notice"
        return components.url
    }

    /// Local mock server profile. The signing key is the test key generated
    /// by `tools/mockserver/server.py`; pass its SPKI base64 here.
    public static func mock(
        host: String = "127.0.0.1",
        port: Int = 8765,
        publicKeyBase64: String
    ) -> AXProtocolConfig {
        AXProtocolConfig(
            scheme: "http",
            host: host,
            port: port,
            appKey: original.appKey,
            publicKeyBase64: publicKeyBase64
        )
    }
}
