import XCTest
import AXTransport

final class AXKVTests: XCTestCase {
    func testDecodeKVRESPFrame() throws {
        let frame = try FixtureLoader.data("kv_resp.bin")
        let blob = try AXKVEnvelope.decode(frame: frame)
        XCTAssertEqual(String(data: blob, encoding: .utf8), #"{"theme":"dark","revision":7}"#)
    }

    func testDecodeKVLaunchFrame() throws {
        let frame = try FixtureLoader.data("kv_launch.bin")
        let blob = try AXKVEnvelope.decode(frame: frame)
        XCTAssertEqual(String(data: blob, encoding: .utf8), #"{"theme":"dark","revision":7}"#)
    }

    func testUnknownHeaderRejected() {
        XCTAssertThrowsError(try AXKVEnvelope.decode(frame: Data("NOPE\nAAAA".utf8)))
    }

    func testCanonicalRequestRewritesPlaceholderKey() throws {
        let lines = [
            "KVREQ-V3",
            "1700000000",
            "/api/v1/app/config",
            AXKVEnvelope.placeholderAppKey,
            "nonce",
            "scope",
            "deadbeef",
            ""
        ]
        let canonical = try AXKVEnvelope.canonicalRequest(lines)
        XCTAssertTrue(canonical.contains(AXKVEnvelope.realAppKey))
        XCTAssertFalse(canonical.contains(AXKVEnvelope.placeholderAppKey))
        XCTAssertEqual(canonical.components(separatedBy: "\n").count, 8)
    }

    func testCanonicalRequestRejectsWrongLineCount() {
        XCTAssertThrowsError(try AXKVEnvelope.canonicalRequest(["KVREQ-V3"]))
    }
}
