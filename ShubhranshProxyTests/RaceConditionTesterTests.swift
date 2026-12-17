//
//  RaceConditionTesterTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

private final class StubRaceURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCodeToReturn = 201

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let resp = HTTPURLResponse(
            url: request.url!,
            statusCode: Self.statusCodeToReturn,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"created":true}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

struct RaceConditionTesterTests {
    @Test func firesConcurrentBurstAndDetectsMissingIdempotencyOnPOST() async {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [StubRaceURLProtocol.self]
        let mockSession = URLSession(configuration: cfg)

        let snap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1_700_000_000,
            method: "POST",
            url: "https://api.example.com/v1/orders",
            host: "api.example.com",
            responseStatus: 201,
            requestHeaders: "POST /v1/orders HTTP/1.1\r\nHost: api.example.com\r\nContent-Type: application/json",
            requestBody: Data(#"{"amount":100}"#.utf8)
        )
        let session = ProxySession(snapshot: snap)
        let result = await RaceConditionTester.fireConcurrentBurst(session: session, count: 5, urlSession: mockSession)

        #expect(result.totalRequests == 5)
        #expect(result.statusCounts[201] == 5)
        #expect(result.potentialRaceDetected)
    }
}
