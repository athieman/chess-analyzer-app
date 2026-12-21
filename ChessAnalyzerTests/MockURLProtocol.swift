import Foundation

/// A URLProtocol that answers from a test-supplied handler instead of the
/// network, so the platform services can be tested without touching
/// chess.com/Lichess (and without flaky live-data dependencies).
final class MockURLProtocol: URLProtocol {
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data("{}".utf8)
    }

    /// Called for every request; decide the response from the URL. Tests set
    /// this in setUp and may count calls through the captured state.
    nonisolated(unsafe) static var handler: ((URLRequest) -> Stub)?
    /// Every request URL, in order, for call-sequence assertions.
    nonisolated(unsafe) static var requestedURLs: [String] = []

    static func reset() {
        handler = nil
        requestedURLs = []
    }

    /// An ephemeral session wired to this mock.
    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestedURLs.append(request.url?.absoluteString ?? "")
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        let stub = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: stub.status,
            httpVersion: "HTTP/1.1",
            headerFields: stub.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Convenience JSON stub builder.
func jsonStub(_ object: Any, status: Int = 200, headers: [String: String] = [:]) -> MockURLProtocol.Stub {
    MockURLProtocol.Stub(
        status: status,
        headers: headers,
        body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
}