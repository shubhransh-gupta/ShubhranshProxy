//
//  FlowWaterfallAnalyzerTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct FlowWaterfallAnalyzerTests {
    @Test func computesBurstOffsetsTotalWallClockAndCriticalPathBottleneck() {
        let s1 = ProxySession(snapshot: HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1000.0,
            method: "GET",
            url: "https://api.example.com/v1/config",
            host: "api.example.com",
            responseStatus: 200,
            durationMs: 80,
            requestHeaders: "",
            requestBody: Data()
        ))
        let s2 = ProxySession(snapshot: HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1000.1,
            method: "GET",
            url: "https://api.example.com/v1/feed",
            host: "api.example.com",
            responseStatus: 200,
            durationMs: 950,
            requestHeaders: "",
            requestBody: Data()
        ))
        let far = ProxySession(snapshot: HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1020.0,
            method: "GET",
            url: "https://api.example.com/v1/later",
            host: "api.example.com",
            responseStatus: 200,
            durationMs: 50,
            requestHeaders: "",
            requestBody: Data()
        ))

        let report = FlowWaterfallAnalyzer.analyzeBurst(around: s1, in: [s1, s2, far], windowSeconds: 3.0)
        #expect(report.entries.count == 2)
        #expect(report.bottleneckSessionID == s2.id)
        #expect(Int(report.totalWallClockMs.rounded()) == 1050)
        #expect(report.entries[1].isCriticalPathBottleneck)
    }
}
