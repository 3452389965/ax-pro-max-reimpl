import Foundation
import XCTest
import AXCore
import AXTransport

enum FixtureLoader {
    private final class BundleToken {}

    private static var bundles: [Bundle] {
        #if SWIFT_PACKAGE
        return [Bundle.module]
        #else
        return [Bundle(for: BundleToken.self), Bundle.main]
        #endif
    }

    static func data(_ name: String) throws -> Data {
        for bundle in bundles {
            if let url = bundle.url(
                forResource: name,
                withExtension: nil,
                subdirectory: "Fixtures"
            ) {
                return try Data(contentsOf: url)
            }
            if let url = bundle.url(forResource: name, withExtension: nil) {
                return try Data(contentsOf: url)
            }
            let direct = bundle.bundleURL
                .appendingPathComponent("Fixtures")
                .appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: direct.path) {
                return try Data(contentsOf: direct)
            }
            if let resourceURL = bundle.resourceURL {
                let viaResource = resourceURL
                    .appendingPathComponent("Fixtures")
                    .appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: viaResource.path) {
                    return try Data(contentsOf: viaResource)
                }
            }
        }
        throw NSError(
            domain: "AXKitTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "missing fixture \(name)"]
        )
    }
}

final class MockTransport: AXHTTPTransporting {
    var statusCode = 200
    var body = Data()
    var failure: Error?
    private(set) var requestedURL: URL?

    func get(
        url: URL,
        headers: [String: String],
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval
    ) async throws -> AXHTTPResponse {
        requestedURL = url
        if let failure {
            throw failure
        }
        let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return AXHTTPResponse(data: body, response: response)
    }
}

func makeTestConfig() -> AXProtocolConfig {
    AXProtocolConfig(
        host: "mock.local",
        port: 443,
        appKey: AXTestKey.appKey,
        publicKeyBase64: AXTestKey.spkiBase64,
        probeTimeout: 1,
        probeRequestTimeout: 1,
        probeResourceTimeout: 1,
        noticeTimeout: 1
    )
}

func makeFixedClock() -> AXClock {
    AXFixedClock(date: Date(timeIntervalSince1970: AXTestKey.issuedAt))
}
