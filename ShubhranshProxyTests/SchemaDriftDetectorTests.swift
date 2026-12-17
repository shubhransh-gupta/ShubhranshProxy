//
//  SchemaDriftDetectorTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct SchemaDriftDetectorTests {
    private func makeSession(id: UUID = UUID(), offsetSeconds: TimeInterval, status: Int = 200, json: String) -> ProxySession {
        let snap = HTTPExchangeSnapshot(
            id: id,
            startedAt: 1_700_000_000 + offsetSeconds,
            method: "GET",
            url: "https://api.example.com/v1/user?page=1",
            host: "api.example.com",
            responseStatus: status,
            requestHeaders: "",
            requestBody: Data(),
            responseBody: Data(json.utf8)
        )
        return ProxySession(snapshot: snap)
    }

    @Test func detectsBreakingRemovedFieldsTypeChangesAndAdditions() {
        let base = makeSession(
            offsetSeconds: 0,
            status: 200,
            json: #"{"user":{"id":123,"name":"Ada","legacyFlag":true}}"#
        )
        let current = makeSession(
            offsetSeconds: 5,
            status: 200,
            json: #"{"user":{"id":"123","name":"Ada","role":"admin"}}"#
        )

        let report = SchemaDriftDetector.compare(current: current, against: [base, current])!
        #expect(report.hasBreakingChanges)
        #expect(report.items.contains { $0.path == "$.user.id" && $0.kind == "Type Changed" && $0.severity == .breaking })
        #expect(report.items.contains { $0.path == "$.user.legacyFlag" && $0.kind == "Removed Field" && $0.severity == .breaking })
        #expect(report.items.contains { $0.path == "$.user.role" && $0.kind == "Added Field" && $0.severity == .nonBreaking })
    }

    @Test func reportsNoDriftWhenSchemasMatch() {
        let base = makeSession(offsetSeconds: 0, json: #"{"items":[{"id":1}]}"#)
        let current = makeSession(offsetSeconds: 10, json: #"{"items":[{"id":99}]}"#)
        let report = SchemaDriftDetector.compare(current: current, against: [base, current])!
        #expect(!report.hasBreakingChanges)
        #expect(report.items.isEmpty)
    }
}
