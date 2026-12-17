//
//  SecretLeakScannerTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct SecretLeakScannerTests {
    @Test func detectsQueryTokensAPIKeysCleartextAuthAndLuhnCards() {
        let testCard = "4111" + "1111" + "1111" + "1111"
        let fakeAWS = "AKIA" + "IOSFODNN7EXAMPLE"
        let snap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1_700_000_000,
            method: "POST",
            url: "http://api.example.com/v1/pay?api_key=my_secret_key_12345",
            host: "api.example.com",
            responseStatus: 200,
            requestHeaders: "POST /v1/pay HTTP/1.1\r\nAuthorization: Bearer abc\r\nHost: api.example.com",
            requestBody: Data(#"{"card":"\#(testCard)"}"#.utf8),
            responseBody: Data(#"{"awsKey":"\#(fakeAWS)"}"#.utf8)
        )
        let session = ProxySession(snapshot: snap)
        let findings = SecretLeakScanner.scan(session: session)

        #expect(findings.contains { $0.category == "Token in URL Query" })
        #expect(findings.contains { $0.category == "Cleartext HTTP Auth" && $0.severity == .critical })
        #expect(findings.contains { $0.category == "Unmasked Credit Card (PAN)" })
        #expect(findings.contains { $0.category == "AWS Access Key" })
    }
}
