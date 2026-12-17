//
//  PerformanceDoctor.swift
//  ShubhranshProxy
//
//  Detects duplicate identical API calls within a 2s window, N+1 sequential parameterized
//  request storms, and large uncompressed payloads (> 50 KB without gzip/br).
//

import Foundation

enum PerformanceFindingKind: String, Equatable {
    case duplicateCall = "Duplicate Call Storm"
    case nPlusOneLoop = "N+1 Sequential Loop"
    case uncompressedPayload = "Uncompressed Large Payload"
}

struct PerformanceFinding: Equatable, Identifiable {
    let id: String
    let kind: PerformanceFindingKind
    let title: String
    let detail: String
    let wastedMs: Double
}

enum PerformanceDoctor {
    static func analyze(session: ProxySession, allSessions: [ProxySession]) -> [PerformanceFinding] {
        guard !session.isCONNECT else { return [] }
        var findings: [PerformanceFinding] = []

        // 1. Duplicate identical calls (same method + full URL) within ±2 seconds
        let duplicates = allSessions.filter { other in
            other.id != session.id
                && !other.isCONNECT
                && other.method.caseInsensitiveCompare(session.method) == .orderedSame
                && other.url == session.url
                && abs(other.startedAt - session.startedAt) <= 2.0
        }
        if !duplicates.isEmpty {
            let wasted = duplicates.reduce(0.0) { $0 + ($1.durationMs ?? 0) }
            findings.append(
                PerformanceFinding(
                    id: "dup-\(session.id)",
                    kind: .duplicateCall,
                    title: "\(duplicates.count + 1)× identical calls within 2s",
                    detail: "Consider deduplicating or caching \(session.method) \(APITrafficCatalog.pathWithoutQuery(from: session.url)).",
                    wastedMs: wasted
                )
            )
        }

        // 2. N+1 sequential loop detection: 3+ calls to same host + normalized pattern (numeric/UUID segments replaced) within 3s
        let normalizedCurrent = normalizedPathPattern(APITrafficCatalog.pathWithoutQuery(from: session.url))
        if normalizedCurrent.contains("{id}") {
            let siblings = allSessions.filter { other in
                !other.isCONNECT
                    && other.host.caseInsensitiveCompare(session.host) == .orderedSame
                    && other.method.caseInsensitiveCompare(session.method) == .orderedSame
                    && normalizedPathPattern(APITrafficCatalog.pathWithoutQuery(from: other.url)) == normalizedCurrent
                    && abs(other.startedAt - session.startedAt) <= 3.0
            }
            if siblings.count >= 3 {
                let totalMs = siblings.reduce(0.0) { $0 + ($1.durationMs ?? 0) }
                findings.append(
                    PerformanceFinding(
                        id: "nplus1-\(session.id)",
                        kind: .nPlusOneLoop,
                        title: "\(siblings.count)× sequential calls to \(normalizedCurrent)",
                        detail: "Batch into a single bulk endpoint to eliminate N+1 round trips.",
                        wastedMs: totalMs
                    )
                )
            }
        }

        // 3. Large uncompressed response (> 50 KB without gzip/br/deflate Content-Encoding)
        let size = session.responseSize ?? session.responseBody?.count ?? 0
        if size > 50 * 1024 {
            let encoding = headerValue(named: "Content-Encoding", in: session.responseHeaders ?? "")?.lowercased() ?? ""
            if !encoding.contains("gzip") && !encoding.contains("br") && !encoding.contains("deflate") {
                findings.append(
                    PerformanceFinding(
                        id: "uncompressed-\(session.id)",
                        kind: .uncompressedPayload,
                        title: "\(size / 1024) KB uncompressed response",
                        detail: "Enable gzip or Brotli compression on \(session.host) to save ~70% bandwidth.",
                        wastedMs: 0
                    )
                )
            }
        }

        return findings
    }

    static func normalizedPathPattern(_ path: String) -> String {
        let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return segments.map { seg in
            if seg.isEmpty { return "" }
            if Int(seg) != nil || UUID(uuidString: seg) != nil {
                return "{id}"
            }
            return seg
        }.joined(separator: "/")
    }

    private static func headerValue(named name: String, in headers: String) -> String? {
        BodyFormatting.parseHeaderPairs(from: headers)
            .first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?
            .value
    }
}
