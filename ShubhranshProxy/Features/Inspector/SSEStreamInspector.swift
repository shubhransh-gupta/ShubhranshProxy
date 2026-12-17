//
//  SSEStreamInspector.swift
//  ShubhranshProxy
//
//  Detects and reassembles AI / LLM Server-Sent Events (OpenAI, Anthropic, Gemini, generic SSE)
//  and computes token counts, throughput (tok/s), and estimated API cost.
//

import Foundation

struct SSEEvent: Equatable, Identifiable {
    let id: Int
    let eventType: String?
    let data: String
    let extractedText: String
}

struct SSEStreamSummary: Equatable {
    let isSSE: Bool
    let provider: String?
    let model: String?
    let events: [SSEEvent]
    let assembledText: String
    let promptTokens: Int?
    let completionTokens: Int?
    let totalTokens: Int?
    let estimatedCostUSD: Double?
    let tokensPerSecond: Double?
}

enum SSEStreamInspector {
    static func parse(body: Data, mimeType: String? = nil, durationMs: Double? = nil) -> SSEStreamSummary {
        guard !body.isEmpty, let raw = String(data: body, encoding: .utf8) else {
            return empty()
        }

        let mimeLooksSSE = mimeType?.lowercased().contains("text/event-stream") == true
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        var events: [SSEEvent] = []
        var currentEventType: String?
        var currentDataLines: [String] = []
        var detectedProvider: String?
        var detectedModel: String?
        var promptTokens: Int?
        var completionTokens: Int?
        var totalTokens: Int?
        var assembled = ""

        func flushEvent() {
            guard !currentDataLines.isEmpty else {
                currentEventType = nil
                return
            }
            let payload = currentDataLines.joined(separator: "\n")
            currentDataLines.removeAll(keepingCapacity: true)
            if payload.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
                events.append(SSEEvent(id: events.count, eventType: currentEventType ?? "done", data: payload, extractedText: ""))
                currentEventType = nil
                return
            }

            let meta = extractChunkMeta(from: payload)
            if detectedProvider == nil, let p = meta.provider { detectedProvider = p }
            if detectedModel == nil, let m = meta.model { detectedModel = m }
            if let pt = meta.promptTokens { promptTokens = pt }
            if let ct = meta.completionTokens { completionTokens = ct }
            if let tt = meta.totalTokens { totalTokens = tt }
            assembled += meta.text

            events.append(
                SSEEvent(
                    id: events.count,
                    eventType: currentEventType,
                    data: payload,
                    extractedText: meta.text
                )
            )
            currentEventType = nil
        }

        for line in lines {
            if line.isEmpty {
                flushEvent()
            } else if line.hasPrefix("event:") {
                currentEventType = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                var val = String(line.dropFirst(5))
                if val.hasPrefix(" ") { val.removeFirst() }
                currentDataLines.append(val)
            }
        }
        flushEvent()

        let hasSSEMarkers = mimeLooksSSE || (!events.isEmpty && raw.contains("data:"))
        guard hasSSEMarkers, !events.isEmpty else {
            return empty()
        }

        if totalTokens == nil, let pt = promptTokens, let ct = completionTokens {
            totalTokens = pt + ct
        }

        let effectiveOutTokens = completionTokens ?? max(0, assembled.count / 4)
        let tokPerSec: Double?
        if let ms = durationMs, ms > 0, effectiveOutTokens > 0 {
            tokPerSec = Double(effectiveOutTokens) / (ms / 1000.0)
        } else {
            tokPerSec = nil
        }

        let cost = estimateCost(model: detectedModel, promptTokens: promptTokens ?? 0, completionTokens: completionTokens ?? 0)

        return SSEStreamSummary(
            isSSE: true,
            provider: detectedProvider ?? "Generic SSE",
            model: detectedModel,
            events: events,
            assembledText: assembled,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: totalTokens,
            estimatedCostUSD: cost,
            tokensPerSecond: tokPerSec
        )
    }

    private static func empty() -> SSEStreamSummary {
        SSEStreamSummary(
            isSSE: false,
            provider: nil,
            model: nil,
            events: [],
            assembledText: "",
            promptTokens: nil,
            completionTokens: nil,
            totalTokens: nil,
            estimatedCostUSD: nil,
            tokensPerSecond: nil
        )
    }

    private static func extractChunkMeta(from payload: String) -> (provider: String?, model: String?, text: String, promptTokens: Int?, completionTokens: Int?, totalTokens: Int?) {
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil, payload, nil, nil, nil)
        }

        let model = obj["model"] as? String ?? obj["modelVersion"] as? String
        var provider: String?
        var text = ""
        var pt: Int?
        var ct: Int?
        var tt: Int?

        // OpenAI Chat Completions: choices[0].delta.content
        if let choices = obj["choices"] as? [[String: Any]] {
            provider = "OpenAI"
            for c in choices {
                if let delta = c["delta"] as? [String: Any], let content = delta["content"] as? String {
                    text += content
                } else if let msg = c["message"] as? [String: Any], let content = msg["content"] as? String {
                    text += content
                }
            }
        }
        // OpenAI Responses API: type == "response.output_text.delta", delta == "..."
        else if let type = obj["type"] as? String, type.contains("output_text.delta"), let delta = obj["delta"] as? String {
            provider = "OpenAI"
            text += delta
        }
        // Anthropic: delta.text
        else if let delta = obj["delta"] as? [String: Any], let t = delta["text"] as? String {
            provider = "Anthropic"
            text += t
        }
        // Gemini: candidates[0].content.parts[*].text
        else if let candidates = obj["candidates"] as? [[String: Any]] {
            provider = "Gemini"
            for cand in candidates {
                if let content = cand["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    for part in parts {
                        if let t = part["text"] as? String {
                            text += t
                        }
                    }
                }
            }
        }

        // Token usage
        if let usage = obj["usage"] as? [String: Any] {
            pt = usage["prompt_tokens"] as? Int ?? usage["input_tokens"] as? Int
            ct = usage["completion_tokens"] as? Int ?? usage["output_tokens"] as? Int
            tt = usage["total_tokens"] as? Int
        } else if let usageMeta = obj["usageMetadata"] as? [String: Any] {
            pt = usageMeta["promptTokenCount"] as? Int
            ct = usageMeta["candidatesTokenCount"] as? Int
            tt = usageMeta["totalTokenCount"] as? Int
        }

        return (provider, model, text, pt, ct, tt)
    }

    private static func estimateCost(model: String?, promptTokens: Int, completionTokens: Int) -> Double? {
        guard promptTokens > 0 || completionTokens > 0 else { return nil }
        let m = (model ?? "").lowercased()
        // Approximate per-1M token rates (USD)
        let (inPer1M, outPer1M): (Double, Double)
        if m.contains("gpt-4o-mini") || m.contains("flash") || m.contains("haiku") {
            (inPer1M, outPer1M) = (0.15, 0.60)
        } else if m.contains("sonnet") || m.contains("gpt-4o") || m.contains("pro") {
            (inPer1M, outPer1M) = (2.50, 10.00)
        } else if m.contains("opus") {
            (inPer1M, outPer1M) = (15.00, 75.00)
        } else {
            (inPer1M, outPer1M) = (1.00, 3.00)
        }
        return (Double(promptTokens) / 1_000_000.0) * inPer1M + (Double(completionTokens) / 1_000_000.0) * outPer1M
    }
}
