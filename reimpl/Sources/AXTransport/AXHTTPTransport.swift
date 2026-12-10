import Foundation
import AXCore

public struct AXHTTPResponse {
    public let data: Data
    public let response: HTTPURLResponse

    public init(data: Data, response: HTTPURLResponse) {
        self.data = data
        self.response = response
    }
}

public protocol AXHTTPTransporting {
    func get(url: URL, headers: [String: String], requestTimeout: TimeInterval, resourceTimeout: TimeInterval) async throws -> AXHTTPResponse
}

public final class AXHTTPTransport: AXHTTPTransporting {
    private let session: URLSession

    public init(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    public func get(
        url: URL,
        headers: [String: String],
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval
    ) async throws -> AXHTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = requestTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AXProtocolError.transport("not an HTTP response")
            }
            return AXHTTPResponse(data: data, response: http)
        } catch let error as URLError {
            if error.code == .timedOut {
                throw AXProtocolError.timedOut
            }
            throw AXProtocolError.transport(error.localizedDescription)
        } catch let error as AXProtocolError {
            throw error
        } catch {
            throw AXProtocolError.transport(error.localizedDescription)
        }
    }
}
