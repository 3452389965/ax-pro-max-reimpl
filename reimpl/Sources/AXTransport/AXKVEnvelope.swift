import Foundation
import AXCore

public enum AXKVEnvelope {
    public static let requestHeader = "KVREQ-V3"
    public static let responseHeader = "KVRESP-V1"
    public static let launchHeader = "KVLAUNCH-V1"
    public static let placeholderAppKey = "ak_131ac113-bc18-4f18-9"
    public static let realAppKey = "ak_opus_card_152_20261101"
    public static let maxBlobLength = 0x4000

    /// Strip "KVRESP-V1\n" / "KVLAUNCH-V1\n" and base64-decode the body.
    public static func decode(frame: Data, maxLength: Int = maxBlobLength) throws -> Data {
        let resp = Data((responseHeader + "\n").utf8)
        let launch = Data((launchHeader + "\n").utf8)
        let body: Data
        if frame.starts(with: resp) {
            body = frame.dropFirst(resp.count)
        } else if frame.starts(with: launch) {
            body = frame.dropFirst(launch.count)
        } else {
            throw AXProtocolError.malformedEnvelope("unknown KV header")
        }
        guard let blob = Data(base64Encoded: body, options: []) else {
            throw AXProtocolError.malformedEnvelope("KV body is not base64")
        }
        guard blob.count <= maxLength else {
            throw AXProtocolError.malformedEnvelope("KV blob too large")
        }
        return blob
    }

    /// 8-line KVREQ-V3 canonicalization: line 3 is rewritten to the real app key.
    public static func canonicalRequest(_ lines: [String]) throws -> String {
        guard lines.count == 8 else {
            throw AXProtocolError.payload("KVREQ must have 8 lines")
        }
        guard lines[0] == requestHeader else {
            throw AXProtocolError.payload("line 0 must be KVREQ-V3")
        }
        guard lines[2].contains("/api/v1/app/") else {
            throw AXProtocolError.payload("line 2 must contain /api/v1/app/")
        }
        guard lines[3] == placeholderAppKey else {
            throw AXProtocolError.payload("line 3 must be the placeholder app key")
        }
        var out = lines
        out[3] = realAppKey
        return out.joined(separator: "\n")
    }
}
