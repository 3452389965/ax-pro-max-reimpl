import Foundation
import AXCore

/// Minimal DER reader: enough to pull the PKCS#1 RSAPublicKey out of a
/// SubjectPublicKeyInfo blob before handing it to Security.framework.
public enum AXDER {
    struct TLV {
        let tag: UInt8
        let content: Data
    }

    static func readTLV(_ data: Data, at offset: inout Int) throws -> TLV {
        guard offset < data.count else {
            throw AXProtocolError.key("DER truncated")
        }
        let tag = data[offset]
        offset += 1
        guard offset < data.count else {
            throw AXProtocolError.key("DER length missing")
        }
        var length = Int(data[offset])
        offset += 1
        if length & 0x80 != 0 {
            let byteCount = length & 0x7F
            guard byteCount > 0, byteCount <= 4, offset + byteCount <= data.count else {
                throw AXProtocolError.key("DER length invalid")
            }
            length = 0
            for _ in 0..<byteCount {
                length = (length << 8) | Int(data[offset])
                offset += 1
            }
        }
        guard offset + length <= data.count else {
            throw AXProtocolError.key("DER value truncated")
        }
        let content = data.subdata(in: offset..<(offset + length))
        offset += length
        return TLV(tag: tag, content: content)
    }

    /// Accepts either:
    ///   SPKI  = SEQUENCE { AlgorithmIdentifier, BIT STRING { 0x00, PKCS#1 } }
    ///   PKCS#1 = SEQUENCE { INTEGER modulus, INTEGER exponent }
    /// The 1.6.0 binary embeds the 270-byte PKCS#1 form, not SPKI.
    public static func rsaPKCS1(fromSPKI raw: Data) throws -> Data {
        // Normalize slices: `Data.dropFirst()` keeps a non-zero startIndex and
        // `readTLV` indexes from 0.
        let data = Data(raw)
        var offset = 0
        let outer = try readTLV(data, at: &offset)
        guard outer.tag == 0x30 else {
            throw AXProtocolError.key("public key is not a SEQUENCE")
        }
        var inner = 0
        let first = try readTLV(outer.content, at: &inner)
        if first.tag == 0x02 {
            // Already PKCS#1 RSAPublicKey.
            return data
        }
        guard first.tag == 0x30 else {
            throw AXProtocolError.key("AlgorithmIdentifier missing")
        }
        let bitString = try readTLV(outer.content, at: &inner)
        guard bitString.tag == 0x03, bitString.content.count > 1 else {
            throw AXProtocolError.key("BIT STRING missing")
        }
        let unused = bitString.content.first ?? 0
        guard unused == 0 else {
            throw AXProtocolError.key("unexpected unused bits")
        }
        return Data(bitString.content.dropFirst())
    }

    /// Modulus bit length of a PKCS#1 RSAPublicKey (2048 for the sample key).
    public static func rsaModulusBits(fromPKCS1 raw: Data) throws -> Int {
        let data = Data(raw)
        var offset = 0
        let outer = try readTLV(data, at: &offset)
        guard outer.tag == 0x30 else {
            throw AXProtocolError.key("PKCS#1 is not a SEQUENCE")
        }
        var inner = 0
        let modulus = try readTLV(outer.content, at: &inner)
        guard modulus.tag == 0x02, !modulus.content.isEmpty else {
            throw AXProtocolError.key("PKCS#1 modulus missing")
        }
        var bytes = [UInt8](modulus.content)
        while bytes.count > 1, bytes.first == 0 {
            bytes.removeFirst()
        }
        guard let first = bytes.first else {
            throw AXProtocolError.key("PKCS#1 modulus empty")
        }
        return bytes.count * 8 - first.leadingZeroBitCount
    }
}
