import XCTest
import AXCore
import AXTransport

final class AXEnvelopeTests: XCTestCase {
    func testSPKIParsesToPKCS1() throws {
        let spki = try XCTUnwrap(Data(base64Encoded: AXTestKey.spkiBase64))
        let pkcs1 = try AXDER.rsaPKCS1(fromSPKI: spki)
        XCTAssertEqual(pkcs1.count, 270)
        XCTAssertEqual(pkcs1.first, UInt8(0x30))
    }

    func testSignedMessageLayout() {
        let data = AXEnvelopeCodec.signedMessage(
            prefix: "AXNET-V1",
            payload: "{\"a\":1}",
            nonce: "n"
        )
        XCTAssertEqual(String(data: data, encoding: .utf8), "AXNET-V1\n{\"a\":1}\nn")
    }

    func testDecodeEnvelopeRejectsExtraKey() {
        let raw = #"{"nonce":"0123456789abcdef0123456789abcdef","payload":"{}","signature":"AA==","x":1}"#
        XCTAssertThrowsError(try AXEnvelopeCodec.decodeEnvelope(Data(raw.utf8)))
    }

    func testDecodeEnvelopeRejectsNonJSON() {
        XCTAssertThrowsError(try AXEnvelopeCodec.decodeEnvelope(Data("not-json".utf8)))
    }

    func testPKCS1IsAcceptedWithoutSPKIWrapper() throws {
        let spki = try XCTUnwrap(Data(base64Encoded: AXTestKey.spkiBase64))
        let pkcs1 = try AXDER.rsaPKCS1(fromSPKI: spki)
        let direct = try AXDER.rsaPKCS1(fromSPKI: pkcs1)
        XCTAssertEqual(direct, pkcs1)
        XCTAssertEqual(try AXDER.rsaModulusBits(fromPKCS1: pkcs1), 2048)
    }

    func testOriginalEmbeddedKeyParses() throws {
        let embedded = try XCTUnwrap(Data(base64Encoded: AXProtocolConfig.original.publicKeyBase64))
        XCTAssertEqual(embedded.count, 270)
        let pkcs1 = try AXDER.rsaPKCS1(fromSPKI: embedded)
        XCTAssertEqual(try AXDER.rsaModulusBits(fromPKCS1: pkcs1), 2048)
        XCTAssertNoThrow(try AXSignatureVerifier(publicKeyBase64: AXProtocolConfig.original.publicKeyBase64))
    }
}
