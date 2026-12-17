//
//  PerformanceDoctorTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct PerformanceDoctorTests {
    private func makeSession(url: String, offset: TimeInterval, durationMs: Double = 120, responseHeaders: String = "", responseSize: Int = 512) -> ProxySession {
        let snap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1_700_000_000 + offset,
            method: "GET",
            url: url,
            host: "api.example.com",
            responseStatus: 200,
            durationMs: durationMs,
            responseSize: responseSize,
            requestHeaders: "GET / HTTP/1.1\r\nHost: api.example.com",
            requestBody: Data(),
            responseHeaders: responseHeaders,
            responseBody: Data(repeating: 0x61, count: min(responseSize, 1024))
        )
        return ProxySession(snapshot: snap)
    }

    @Test func detectsDuplicateCallsNPlusOneLoopAndUncompressedLargePayload() {
        let s1 = makeSession(url: "https://api.example.com/v1/users/101", offset: 0.0, responseSize: 64 * 1024)
        let s2 = makeSession(url: "https://api.example.com/v1/users/101", offset: 0.4)
        let s3 = makeSession(url: "https://api.example.com/v1/users/102", offset: 0.8)
        let s4 = makeSession(url: "https://api.example.com/v1/users/103", offset: 1.2)

        let findings = PerformanceDoctor.analyze(session: s1, allSessions: [s1, s2, s3, s4])
        #expect(findings.contains { $0.kind == .duplicateCall })
        #expect(findings.contains { $0.kind == .nPlusOneLoop })
        #expect(findings.contains { $0.kind == .uncompressedPayload })
    }
}
