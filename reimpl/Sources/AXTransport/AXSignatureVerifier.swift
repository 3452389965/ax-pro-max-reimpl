import Foundation
import AXCore
import Security

public final class AXSignatureVerifier {
    private let key: SecKey

    public init(publicKeyBase64: String) throws {
        guard let keyData = Data(base64Encoded: publicKeyBase64, options: []) else {
            throw AXProtocolError.key("public key is not base64")
        }
        let pkcs1 = try AXDER.rsaPKCS1(fromSPKI: keyData)
        let bits = try AXDER.rsaModulusBits(fromPKCS1: pkcs1)
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: bits
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, &error) else {
            let reason = error?.takeRetainedValue().localizedDescription ?? "SecKeyCreateWithData failed"
            throw AXProtocolError.key(reason)
        }
        self.key = key
    }

    public func verify(signatureBase64: String, message: Data) throws {
        guard let signature = Data(base64Encoded: signatureBase64, options: []) else {
            throw AXProtocolError.malformedEnvelope("signature is not base64")
        }
        var error: Unmanaged<CFError>?
        let ok = SecKeyVerifySignature(
            key,
            .rsaSignatureMessagePSSSHA256,
            message as CFData,
            signature as CFData,
            &error
        )
        if !ok {
            _ = error?.takeRetainedValue()
            throw AXProtocolError.badSignature
        }
    }
}
