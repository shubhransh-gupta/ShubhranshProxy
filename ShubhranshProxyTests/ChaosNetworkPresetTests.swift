//
//  ChaosNetworkPresetTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct ChaosNetworkPresetTests {
    @Test func subwayTunnelAndElevatorDropInjectExpectedChaosFailuresAndJitter() {
        let subway = ThrottleSnapshot.profile(.subwayTunnel)
        #expect(subway.isEnabled)
        #expect(subway.effectiveLatencyMs(randomUnit: 0.0) == 2500)
        #expect(subway.effectiveLatencyMs(randomUnit: 0.5) == 3100)
        #expect(subway.shouldInjectChaosFailure(randomUnit: 0.10) == 504)
        #expect(subway.shouldInjectChaosFailure(randomUnit: 0.80) == nil)

        let elevator = ThrottleSnapshot.profile(.elevatorDrop)
        #expect(elevator.shouldInjectChaosFailure(randomUnit: 0.40) == 502)
        #expect(elevator.shouldInjectChaosFailure(randomUnit: 0.60) == nil)

        let rateLimit = ThrottleSnapshot.profile(.rateLimitChaos)
        #expect(rateLimit.shouldInjectChaosFailure(randomUnit: 0.10) == 429)

        let response = ThrottleSnapshot.chaosFailureHTTPResponse(statusCode: 504, url: "https://api.example.com/v1/feed")
        let str = String(data: response, encoding: .utf8) ?? ""
        #expect(str.contains("HTTP/1.1 504"))
        #expect(str.contains("Simulated Chaos Network Failure"))
    }
}
