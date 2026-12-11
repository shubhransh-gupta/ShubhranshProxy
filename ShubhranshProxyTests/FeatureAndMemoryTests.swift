//
//  FeatureAndMemoryTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Network
import Testing
@testable import ShubhranshProxy

struct FeatureAndMemoryTests {
    @Test func jwtInspectorDecodesAndDetectsClaims() {
        // {"alg":"HS256","typ":"JWT"}.{"sub":"user_123","iss":"shubhransh.proxy","exp":4102444800}.sig
        let header = Data("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let payload = Data("{\"sub\":\"user_123\",\"iss\":\"shubhransh.proxy\",\"exp\":4102444800}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let token = "\(header).\(payload).signature12345"

        let decoded = JWTInspector.decode(token: token, source: "Request Headers")
        #expect(decoded != nil)
        #expect(decoded?.subject == "user_123")
        #expect(decoded?.issuer == "shubhransh.proxy")
        #expect(decoded?.isExpired == false)
    }

    @Test func streamSafeRedactsHeadersAndJSON() {
        let headers = "GET /v1/me HTTP/1.1\r\nHost: api.example.com\r\nAuthorization: Bearer secret_abc_123\r\nCookie: sid=xyz\r\n\r\n"
        let redactedHeaders = JWTInspector.redactHeaders(headers)
        #expect(!redactedHeaders.contains("secret_abc_123"))
        #expect(!redactedHeaders.contains("sid=xyz"))
        #expect(redactedHeaders.contains("Host: api.example.com"))

        let json = "{\"user\":\"alice\",\"access_token\":\"tok_999\",\"password\":\"hunter2\"}"
        let redactedJSON = JWTInspector.redactBodyText(json)
        #expect(!redactedJSON.contains("tok_999"))
        #expect(!redactedJSON.contains("hunter2"))
        #expect(redactedJSON.contains("alice"))
    }

    @Test func codegenExportsSwiftAndFetch() {
        let session = ProxySession(snapshot: HTTPExchangeSnapshot(
            id: UUID(),
            startedAt: 1000,
            method: "POST",
            url: "https://api.example.com/v1/login",
            host: "api.example.com",
            requestHeaders: "POST /v1/login HTTP/1.1\r\nHost: api.example.com\r\nContent-Type: application/json\r\n\r\n",
            requestBody: Data("{\"ok\":true}".utf8)
        ))
        let swift = HARExporter.exportSwiftURLSession(session: session)
        let js = HARExporter.exportFetchJS(session: session)
        #expect(swift.contains("URLSession.shared.data(for: request)"))
        #expect(swift.contains("Content-Type"))
        #expect(js.contains("await fetch(\"https://api.example.com/v1/login\""))
        #expect(js.contains("method: \"POST\""))
    }

    @Test func leafCertificateSupportsIPLiteralSAN() throws {
        let root = try CertificateAuthority.generateRootCA()
        let leaf = try CertificateAuthority.issueLeafCertificate(
            for: "192.168.1.50",
            signedBy: root,
            rootPrivateKeyPEM: root.privateKeyPEM
        )
        #expect(leaf.certificateChainPEM.contains("BEGIN CERTIFICATE"))
    }

    @Test func bodyFormattingLooksLikeJSONHandlesLeadingWhitespace() {
        let data = Data("   \n\t  {\"hello\": \"world\"}".utf8)
        #expect(BodyFormatting.looksLikeJSON(data))
        #expect(!BodyFormatting.looksLikeJSON(Data("<html></html>".utf8)))
    }

    @Test func onboardingPortalServesRootCADEROverProxy() async throws {
        let port = 19888
        let root = try CertificateAuthority.generateRootCA()
        let service = HTTPProxyService()
        let callbacks = ProxyRuntimeCallbacks(
            onHTTPExchange: { _ in },
            onCONNECT: { _, _, _, _, _, _ in },
            onRemoteClientConnected: { _ in },
            onRemoteClientDisconnected: { _ in },
            mapLocalRules: { [] },
            mapRemoteRules: { [] },
            sslSettings: { SSLProxySettings() },
            leafCertificate: { _ in throw CertificateMailbox.CertificateMailboxError.providerNotConfigured },
            blockListSettings: { BlockListSnapshot() },
            rewriteRules: { [] },
            rewriteEnabled: { false },
            throttleSettings: { .off },
            shouldBreakRequest: { _ in false },
            shouldBreakResponse: { _ in false },
            awaitBreakpoint: { _ in BreakpointDecision(action: .forward, modifiedData: nil) },
            rootCACertificateDER: { root.certificateDER }
        )

        try await service.start(
            configuration: HTTPProxyConfiguration(listenHost: "127.0.0.1", listenPort: port),
            callbacks: callbacks
        )
        try await Task.sleep(for: .milliseconds(120))

        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(integerLiteral: UInt16(port)), using: .tcp)
        let responseData: Data = try await withCheckedThrowingContinuation { cont in
            let queue = DispatchQueue(label: "test.onboarding.client")
            var received = Data()
            var resumed = false
            func finish(_ result: Result<Data, Error>) {
                guard !resumed else { return }
                resumed = true
                conn.cancel()
                cont.resume(with: result)
            }
            func receiveNext() {
                conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let data { received.append(data) }
                    if isComplete || error != nil {
                        finish(.success(received))
                    } else {
                        receiveNext()
                    }
                }
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "GET http://shubhransh.proxy/ssl HTTP/1.1\r\nHost: shubhransh.proxy\r\nConnection: close\r\n\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { err in
                        if let err { finish(.failure(err)); return }
                        receiveNext()
                    })
                case .failed(let err):
                    finish(.failure(err))
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
        await service.stop()

        let sep = Data("\r\n\r\n".utf8)
        let range = responseData.range(of: sep)!
        let headerText = String(decoding: responseData[..<range.lowerBound], as: UTF8.self)
        let body = responseData[range.upperBound...]
        #expect(headerText.contains("200 OK"))
        #expect(headerText.contains("application/x-x509-ca-cert"))
        #expect(Data(body) == root.certificateDER)
    }
}
