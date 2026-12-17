//
//  RaceConditionTester.swift
//  ShubhranshProxy
//
//  Fires N concurrent identical requests to stress-test idempotency keys,
//  double-submit protection, and backend race conditions.
//

import Foundation

struct RaceBurstResult: Sendable, Equatable {
    let totalRequests: Int
    let statusCounts: [Int: Int]
    let failedNetworkCount: Int
    let potentialRaceDetected: Bool
    let summary: String
}

enum RaceConditionTester {
    static func buildURLRequest(from session: ProxySession) -> URLRequest? {
        guard let url = URL(string: session.url) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = session.method
        for pair in BodyFormatting.parseHeaderPairs(from: session.requestHeaders) {
            let lower = pair.name.lowercased()
            if lower == "host" || lower == "content-length" || lower == "proxy-connection" {
                continue
            }
            req.setValue(pair.value, forHTTPHeaderField: pair.name)
        }
        if !session.requestBody.isEmpty {
            req.httpBody = session.requestBody
        }
        return req
    }

    static func fireConcurrentBurst(
        session: ProxySession,
        count: Int = 5,
        urlSession: URLSession = .shared
    ) async -> RaceBurstResult {
        guard let req = buildURLRequest(from: session), count > 0 else {
            return RaceBurstResult(
                totalRequests: 0,
                statusCounts: [:],
                failedNetworkCount: 0,
                potentialRaceDetected: false,
                summary: "Invalid URL for race test."
            )
        }

        let statuses: [Int?] = await withTaskGroup(of: Int?.self) { group in
            for _ in 0..<count {
                group.addTask {
                    do {
                        let (_, response) = try await urlSession.data(for: req)
                        return (response as? HTTPURLResponse)?.statusCode
                    } catch {
                        return nil
                    }
                }
            }
            var out: [Int?] = []
            for await s in group {
                out.append(s)
            }
            return out
        }

        var counts: [Int: Int] = [:]
        var networkFails = 0
        for s in statuses {
            if let code = s {
                counts[code, default: 0] += 1
            } else {
                networkFails += 1
            }
        }

        let success2xx = counts.filter { (200..<300).contains($0.key) }.values.reduce(0, +)
        let server5xx = counts.filter { $0.key >= 500 }.values.reduce(0, +)
        let isMutating = ["POST", "PUT", "PATCH", "DELETE"].contains(session.method.uppercased())
        let hasIdempotencyKey = BodyFormatting.parseHeaderPairs(from: session.requestHeaders)
            .contains { $0.name.localizedCaseInsensitiveContains("idempotency") }

        let raceDetected = (isMutating && !hasIdempotencyKey && success2xx >= 2) || server5xx > 0
        let breakdown = counts.keys.sorted().map { "\($0)×\(counts[$0]!)" }.joined(separator: ", ")
        let summary = raceDetected
            ? "Potential race/missing idempotency (\(count)x): \(breakdown)"
            : "Burst complete (\(count)x): \(breakdown)"

        return RaceBurstResult(
            totalRequests: count,
            statusCounts: counts,
            failedNetworkCount: networkFails,
            potentialRaceDetected: raceDetected,
            summary: summary
        )
    }
}
