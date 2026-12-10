import XCTest
import AXCore
import AXTransport

final class AXNoticeClientTests: XCTestCase {
    private func makeClient(_ transport: MockTransport) throws -> AXNoticeClient {
        try AXNoticeClient(
            config: makeTestConfig(),
            transport: transport,
            clock: makeFixedClock(),
            nonceProvider: { AXTestKey.nonce }
        )
    }

    private func fetch(_ fixture: String) async throws -> AXNotice {
        let transport = MockTransport()
        transport.body = try FixtureLoader.data(fixture)
        let client = try makeClient(transport)
        return try await client.fetch()
    }

    func testNoticeOK() async throws {
        let notice = try await fetch("notice_ok.json")
        XCTAssertEqual(notice.revision, 3)
        XCTAssertEqual(notice.title, "AX Pro Max 1.6.0")
        XCTAssertEqual(notice.badge, "NEW")
        XCTAssertEqual(notice.button, "知道了")
    }

    func testNoticeWrongScope() async throws {
        do {
            _ = try await fetch("notice_wrong_scope.json")
            XCTFail("expected rejection")
        } catch let error as AXProtocolError {
            XCTAssertEqual(error, .payload("scope mismatch"))
        }
    }

    func testNoticePartialFieldsFallBackToEmpty() async throws {
        let notice = try await fetch("notice_partial.json")
        XCTAssertEqual(notice.revision, 4)
        XCTAssertEqual(notice.title, "部分字段")
        XCTAssertEqual(notice.badge, "")
        XCTAssertEqual(notice.content, "")
        XCTAssertEqual(notice.button, "")
    }

    func testNoticeStaleRevisionRejected() async throws {
        let suite = "ax.tests.notice.\(UUID().uuidString)"
        let store = AXStore(suiteName: suite)
        store.set(4, for: .noticeRevision)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let transport = MockTransport()
        transport.body = try FixtureLoader.data("notice_ok.json")
        let client = try AXNoticeClient(
            config: makeTestConfig(),
            transport: transport,
            clock: makeFixedClock(),
            store: store,
            nonceProvider: { AXTestKey.nonce }
        )
        do {
            _ = try await client.fetch()
            XCTFail("expected stale rejection")
        } catch let error as AXProtocolError {
            XCTAssertEqual(error, .payload("stale revision 3 < 4"))
        }
    }

    func testNoticeBadSignature() async throws {
        let raw = try FixtureLoader.data("notice_ok.json")
        guard var envelope = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let signatureBase64 = envelope["signature"] as? String,
              var signature = Data(base64Encoded: signatureBase64) else {
            XCTFail("bad fixture")
            throw AXProtocolError.malformedEnvelope("bad fixture")
        }
        let last = signature.count - 1
        signature[last] = signature[last] ^ 0x01
        envelope["signature"] = signature.base64EncodedString()

        let transport = MockTransport()
        transport.body = try JSONSerialization.data(withJSONObject: envelope)
        let client = try makeClient(transport)
        do {
            _ = try await client.fetch()
            XCTFail("expected rejection")
        } catch let error as AXProtocolError {
            XCTAssertEqual(error, .badSignature)
        }
    }
}
