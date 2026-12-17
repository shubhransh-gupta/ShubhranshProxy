//
//  SSEStreamInspectorTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Testing
@testable import ShubhranshProxy

struct SSEStreamInspectorTests {
    @Test func reassemblesOpenAISSEStreamAndComputesMetrics() {
        let raw = """
        data: {"id":"1","model":"gpt-4o-mini","choices":[{"delta":{"content":"Hello"}}]}

        data: {"id":"1","model":"gpt-4o-mini","choices":[{"delta":{"content":" world!"}}]}

        data: {"id":"1","model":"gpt-4o-mini","choices":[],"usage":{"prompt_tokens":100,"completion_tokens":20,"total_tokens":120}}

        data: [DONE]
        """
        let summary = SSEStreamInspector.parse(
            body: Data(raw.utf8),
            mimeType: "text/event-stream",
            durationMs: 1000
        )
        #expect(summary.isSSE)
        #expect(summary.provider == "OpenAI")
        #expect(summary.model == "gpt-4o-mini")
        #expect(summary.assembledText == "Hello world!")
        #expect(summary.promptTokens == 100)
        #expect(summary.completionTokens == 20)
        #expect(summary.totalTokens == 120)
        #expect(summary.tokensPerSecond == 20.0)
        #expect(summary.estimatedCostUSD != nil)
    }

    @Test func reassemblesAnthropicAndGeminiSSEStreams() {
        let anthropic = """
        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi "}}

        event: content_block_delta
        data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Claude"}}
        """
        let aRes = SSEStreamInspector.parse(body: Data(anthropic.utf8), mimeType: "text/event-stream")
        #expect(aRes.isSSE)
        #expect(aRes.provider == "Anthropic")
        #expect(aRes.assembledText == "Hi Claude")

        let gemini = """
        data: {"candidates":[{"content":{"parts":[{"text":"Gemini "}]}}],"modelVersion":"gemini-2.5-flash"}

        data: {"candidates":[{"content":{"parts":[{"text":"rocks"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5,"totalTokenCount":15}}
        """
        let gRes = SSEStreamInspector.parse(body: Data(gemini.utf8), mimeType: "text/event-stream")
        #expect(gRes.isSSE)
        #expect(gRes.provider == "Gemini")
        #expect(gRes.model == "gemini-2.5-flash")
        #expect(gRes.assembledText == "Gemini rocks")
        #expect(gRes.totalTokens == 15)
    }

    @Test func ignoresPlainJSONPayload() {
        let plain = Data(#"{"ok":true}"#.utf8)
        let res = SSEStreamInspector.parse(body: plain, mimeType: "application/json")
        #expect(!res.isSSE)
    }
}
