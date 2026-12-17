//
//  FlowWaterfallAnalyzer.swift
//  ShubhranshProxy
//
//  Groups nearby requests into a screen/action burst and computes timeline offsets,
//  total wall-clock screen load time, and the critical-path bottleneck request.
//

import Foundation

struct WaterfallEntry: Equatable, Identifiable {
    let id: UUID
    let method: String
    let label: String
    let status: Int?
    let offsetMs: Double
    let durationMs: Double
    let isCriticalPathBottleneck: Bool
}

struct FlowBurstReport: Equatable {
    let entries: [WaterfallEntry]
    let totalWallClockMs: Double
    let bottleneckSessionID: UUID?
}

enum FlowWaterfallAnalyzer {
    static func analyzeBurst(
        around anchor: ProxySession,
        in sessions: [ProxySession],
        windowSeconds: TimeInterval = 3.0
    ) -> FlowBurstReport {
        let burst = sessions
            .filter { !$0.isCONNECT && abs($0.startedAt - anchor.startedAt) <= windowSeconds }
            .sorted { $0.startedAt < $1.startedAt }

        guard let earliest = burst.first else {
            return FlowBurstReport(entries: [], totalWallClockMs: 0, bottleneckSessionID: nil)
        }

        let baseTime = earliest.startedAt
        var maxFinishMs = 0.0
        var bottleneckID: UUID?

        for s in burst {
            let offMs = max(0, (s.startedAt - baseTime) * 1000.0)
            let durMs = max(1.0, s.durationMs ?? 0)
            let finishMs = offMs + durMs
            if finishMs >= maxFinishMs {
                maxFinishMs = finishMs
                bottleneckID = s.id
            }
        }

        let entries = burst.map { s in
            let offMs = max(0, (s.startedAt - baseTime) * 1000.0)
            let durMs = max(1.0, s.durationMs ?? 0)
            return WaterfallEntry(
                id: s.id,
                method: s.method,
                label: "\(s.host)\(APITrafficCatalog.pathWithoutQuery(from: s.url))",
                status: s.responseStatus,
                offsetMs: offMs,
                durationMs: durMs,
                isCriticalPathBottleneck: s.id == bottleneckID
            )
        }

        return FlowBurstReport(
            entries: entries,
            totalWallClockMs: maxFinishMs,
            bottleneckSessionID: bottleneckID
        )
    }
}
