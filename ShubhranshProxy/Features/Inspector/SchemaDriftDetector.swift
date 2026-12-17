//
//  SchemaDriftDetector.swift
//  ShubhranshProxy
//
//  Compares a captured JSON response against the earliest baseline capture for the
//  same endpoint (METHOD + host + path) and flags breaking & non-breaking schema drift.
//

import Foundation

enum SchemaValueType: String, Equatable {
    case object
    case array
    case string
    case number
    case bool
    case null
}

enum DriftSeverity: String, Equatable {
    case breaking
    case nonBreaking
}

struct SchemaDriftItem: Equatable, Identifiable {
    let id: String
    let path: String
    let kind: String
    let detail: String
    let severity: DriftSeverity
}

struct SchemaDriftReport: Equatable {
    let endpointKey: String
    let baselineSessionID: UUID
    let items: [SchemaDriftItem]

    var hasBreakingChanges: Bool {
        items.contains { $0.severity == .breaking }
    }
}

enum SchemaDriftDetector {
    static func compare(current: ProxySession, against sessions: [ProxySession]) -> SchemaDriftReport? {
        guard !current.isCONNECT,
              let currentBody = current.responseBody,
              !currentBody.isEmpty,
              let currentJSON = try? JSONSerialization.jsonObject(with: currentBody) else {
            return nil
        }

        let currentPath = APITrafficCatalog.pathWithoutQuery(from: current.url)
        let endpointKey = "\(current.method.uppercased()) \(current.host.lowercased())\(currentPath)"

        // Find an earlier baseline session for the same endpoint with valid JSON
        guard let baseline = sessions.first(where: { candidate in
            candidate.id != current.id
                && !candidate.isCONNECT
                && candidate.startedAt <= current.startedAt
                && candidate.method.caseInsensitiveCompare(current.method) == .orderedSame
                && candidate.host.caseInsensitiveCompare(current.host) == .orderedSame
                && APITrafficCatalog.pathWithoutQuery(from: candidate.url) == currentPath
                && (candidate.responseBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } != nil)
        }),
              let baseBody = baseline.responseBody,
              let baseJSON = try? JSONSerialization.jsonObject(with: baseBody) else {
            return nil
        }

        var items: [SchemaDriftItem] = []

        if let baseStatus = baseline.responseStatus, let curStatus = current.responseStatus,
           (200..<300).contains(baseStatus), curStatus >= 400 {
            items.append(
                SchemaDriftItem(
                    id: "status-\(baseStatus)-\(curStatus)",
                    path: "HTTP Status",
                    kind: "Status Regression",
                    detail: "\(baseStatus) → \(curStatus)",
                    severity: .breaking
                )
            )
        }

        var baseSchema: [String: SchemaValueType] = [:]
        var curSchema: [String: SchemaValueType] = [:]
        collectSchema(baseJSON, path: "$", into: &baseSchema)
        collectSchema(currentJSON, path: "$", into: &curSchema)

        for key in baseSchema.keys.sorted() {
            let baseType = baseSchema[key]!
            if let curType = curSchema[key] {
                if curType != baseType {
                    items.append(
                        SchemaDriftItem(
                            id: "type-\(key)",
                            path: key,
                            kind: "Type Changed",
                            detail: "\(baseType.rawValue) → \(curType.rawValue)",
                            severity: .breaking
                        )
                    )
                }
            } else {
                items.append(
                    SchemaDriftItem(
                        id: "removed-\(key)",
                        path: key,
                        kind: "Removed Field",
                        detail: "was \(baseType.rawValue)",
                        severity: .breaking
                    )
                )
            }
        }

        for key in curSchema.keys.sorted() where baseSchema[key] == nil {
            let curType = curSchema[key]!
            items.append(
                SchemaDriftItem(
                    id: "added-\(key)",
                    path: key,
                    kind: "Added Field",
                    detail: curType.rawValue,
                    severity: .nonBreaking
                )
            )
        }

        return SchemaDriftReport(
            endpointKey: endpointKey,
            baselineSessionID: baseline.id,
            items: items
        )
    }

    static func collectSchema(_ value: Any, path: String, into out: inout [String: SchemaValueType]) {
        if let dict = value as? [String: Any] {
            out[path] = .object
            for (k, v) in dict {
                collectSchema(v, path: "\(path).\(k)", into: &out)
            }
        } else if let arr = value as? [Any] {
            out[path] = .array
            if let first = arr.first {
                collectSchema(first, path: "\(path)[]", into: &out)
            }
        } else if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                out[path] = .bool
            } else {
                out[path] = .number
            }
        } else if value is String {
            out[path] = .string
        } else if value is NSNull {
            out[path] = .null
        }
    }
}
