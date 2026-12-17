//
//  AuthTokenWatchdogTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct AuthTokenWatchdogTests {
    private func makeJWT(exp: TimeInterval) -> String {
        let header = Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payload = Data(#"{"sub":"u1","exp":\#(Int(exp))}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(header).\(payload).sig"
    }

    @Test func diagnosesExpiredJWTAndFindsFreshTokenFromNewerRefreshResponse() {
        let reqTime: TimeInterval = 1_700_000_100
        let expiredJWT = makeJWT(exp: reqTime - 45)
        let failedSnap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: reqTime,
            method: "GET",
            url: "https://api.example.com/v1/profile",
            host: "api.example.com",
            responseStatus: 401,
            requestHeaders: "GET /v1/profile HTTP/1.1\r\nAuthorization: Bearer \(expiredJWT)\r\nHost: api.example.com",
            requestBody: Data(),
            responseBody: Data(#"{"error":"unauthorized"}"#.utf8)
        )
        let refreshSnap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: reqTime + 2,
            method: "POST",
            url: "https://api.example.com/v1/auth/refresh",
            host: "api.example.com",
            responseStatus: 200,
            requestHeaders: "Host: api.example.com",
            requestBody: Data(),
            responseBody: Data(#"{"access_token":"fresh_tok_999"}"#.utf8)
        )
        let failed = ProxySession(snapshot: failedSnap)
        let refresh = ProxySession(snapshot: refreshSnap)

        let diag = AuthTokenWatchdog.diagnose(session: failed, allSessions: [failed, refresh])!
        #expect(diag.isAuthFailure)
        #expect(diag.reason.contains("expired 45s before"))
        #expect(diag.latestFreshToken == "fresh_tok_999")

        let curl = AuthTokenWatchdog.replayedCURL(for: failed, freshToken: diag.latestFreshToken!)
        #expect(curl.contains("Authorization: Bearer fresh_tok_999"))
    }
}
