import XCTest
import AXCore
import AXTransport

final class AXLicenseClientTests: XCTestCase {
    private func makeClient(_ transport: MockTransport) throws -> AXLicenseClient {
        try AXLicenseClient(
            config: makeTestConfig(),
            transport: transport,
            clock: makeFixedClock(),
            nonceProvider: { AXTestKey.nonce }
        )
    }

    private func probe(_ fixture: String) async throws -> AXProbeResult {
        let transport = MockTransport()
        transport.body = try FixtureLoader.data(fixture)
        let client = try makeClient(transport)
        return await client.probe()
    }

    func testProbeOK() async throws {
        let result = try await probe("probe_ok.json")
        XCTAssertEqual(result.status, .ok)
        XCTAssertTrue(result.ready)
        XCTAssertEqual(result.payload?.appKey, AXTestKey.appKey)
    }

    func testProbeDenied() async throws {
        let result = try await probe("probe_denied.json")
        XCTAssertEqual(result.status, .denied)
        XCTAssertFalse(result.ready)
    }

    func testProbeNumericReadyAccepted() async throws {
        let result = try await probe("probe_ready_number.json")
        XCTAssertEqual(result.status, .ok)
        XCTAssertTrue(result.ready)
    }

    func testProbeBadSignature() async throws {
        let result = try await probe("probe_bad_signature.json")
        XCTAssertEqual(result.status, .denied)
        XCTAssertTrue(result.detail.contains("signature"))
    }

    func testProbeNonceMismatch() async throws {
        let result = try await probe("probe_nonce_mismatch.json")
        XCTAssertEqual(result.status, .denied)
        XCTAssertTrue(result.detail.contains("nonce"))
    }

    func testProbeStaleIssuedAt() async throws {
        let result = try await probe("probe_stale.json")
        XCTAssertEqual(result.status, .denied)
        XCTAssertTrue(result.detail.contains("window"))
    }

    func testProbeExtraKeyIsFormatError() async throws {
        let result = try await probe("probe_extra_key.json")
        XCTAssertEqual(result.status, .transportError)
        XCTAssertTrue(result.detail.contains("5 keys"))
    }

    func testProbeBadSchemaTypeIsFormatError() async throws {
        let result = try await probe("probe_bad_schema_type.json")
        XCTAssertEqual(result.status, .transportError)
        XCTAssertTrue(result.detail.contains("schema"))
    }

    func testProbeOversizeBody() async throws {
        let result = try await probe("probe_oversize.json")
        XCTAssertEqual(result.status, .transportError)
        XCTAssertTrue(result.detail.contains("body too large"))
    }

    func testProbeHTTPError() async throws {
        let transport = MockTransport()
        transport.statusCode = 500
        let client = try makeClient(transport)
        let result = await client.probe()
        XCTAssertEqual(result.status, .transportError)
        XCTAssertTrue(result.detail.contains("500"))
    }

    func testProbeTimeout() async throws {
        let transport = MockTransport()
        transport.failure = AXProtocolError.timedOut
        let client = try makeClient(transport)
        let result = await client.probe()
        XCTAssertEqual(result.status, .timeout)
    }

    func testProbeTransportFailure() async throws {
        let transport = MockTransport()
        transport.failure = AXProtocolError.transport("offline")
        let client = try makeClient(transport)
        let result = await client.probe()
        XCTAssertEqual(result.status, .transportError)
    }
}
