//
//  ThrottleSnapshot.swift — Phase 4
//
//  Created by Shubhransh Gupta

import Foundation

struct ThrottleSnapshot: Sendable, Equatable, Codable {
    var isEnabled = false
    var bytesPerSecond: Int = 0
    var latencyMs: Int = 0
    var jitterMs: Int = 0
    var failureRate: Double = 0
    var failureStatusCode: Int = 0

    static let off = ThrottleSnapshot(isEnabled: false, bytesPerSecond: 0, latencyMs: 0)

    func effectiveLatencyMs(randomUnit: Double = Double.random(in: 0..<1)) -> Int {
        guard isEnabled else { return 0 }
        let clamped = min(max(randomUnit, 0), 0.999999)
        return latencyMs + Int(Double(max(0, jitterMs)) * clamped)
    }

    func shouldInjectChaosFailure(randomUnit: Double = Double.random(in: 0..<1)) -> Int? {
        guard isEnabled, failureRate > 0, failureStatusCode >= 400 else { return nil }
        return randomUnit < failureRate ? failureStatusCode : nil
    }

    static func chaosFailureHTTPResponse(statusCode: Int, url: String) -> Data {
        let reason = HTTPURLResponse.localizedString(forStatusCode: statusCode)
        let body = #"{"error":"Simulated Chaos Network Failure","status":\#(statusCode),"url":"\#(url)"}"#
        let raw = "HTTP/1.1 \(statusCode) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        return Data(raw.utf8)
    }

    static func profile(_ profile: ThrottleProfileStore.Profile, customBytesPerSecond: Int = 50_000) -> ThrottleSnapshot {
        switch profile {
        case .off:
            return .off
        case .slow3G:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 780 * 1024 / 8, latencyMs: 2000)
        case .fast3G:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 1_600 * 1024 / 8, latencyMs: 562)
        case .lte:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 12_000 * 1024 / 8, latencyMs: 70)
        case .subwayTunnel:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 250 * 1024 / 8, latencyMs: 2500, jitterMs: 1200, failureRate: 0.25, failureStatusCode: 504)
        case .elevatorDrop:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 128 * 1024 / 8, latencyMs: 4000, jitterMs: 1500, failureRate: 0.50, failureStatusCode: 502)
        case .rateLimitChaos:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 0, latencyMs: 150, jitterMs: 300, failureRate: 0.20, failureStatusCode: 429)
        case .highJitter:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: 1_500 * 1024 / 8, latencyMs: 200, jitterMs: 900)
        case .custom:
            return ThrottleSnapshot(isEnabled: true, bytesPerSecond: max(1024, customBytesPerSecond), latencyMs: 0)
        }
    }
}
