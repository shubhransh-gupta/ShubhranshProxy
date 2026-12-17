//
//  HTMLReportExporterTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct HTMLReportExporterTests {
    @Test func exportsSelfContainedHTMLWithRedactedSecrets() {
        let snap = HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1_700_000_000,
            method: "POST",
            url: "https://api.example.com/v1/login",
            host: "api.example.com",
            responseStatus: 500,
            requestHeaders: "POST /v1/login HTTP/1.1\r\nAuthorization: Bearer super_secret_token_abc\r\nCookie: sid=xyz",
            requestBody: Data(#"{"email":"dev@example.com"}"#.utf8),
            responseHeaders: "HTTP/1.1 500 Internal Server Error\r\nSet-Cookie: s=1",
            responseBody: Data(#"{"error":"boom"}"#.utf8)
        )
        let session = ProxySession(snapshot: snap)
        let html = HTMLReportExporter.exportHTML(sessions: [session], redactSensitive: true)

        #expect(html.contains("ShubhranshProxy — Shareable Bug Report"))
        #expect(html.contains("Stream-Safe Redacted"))
        #expect(html.contains("https://api.example.com/v1/login"))
        #expect(!html.contains("super_secret_token_abc"))
    }
}
