//
//  FeatureAndMemoryTests.swift
//  ShubhranshProxyTests
//

import Foundation
import Network
import NIOCore
import NIOPosix
import NIOSSL
import Testing
@testable import ShubhranshProxy

struct FeatureAndMemoryTests {
    @Test @MainActor func sessionStoreEvictsOldestDataWhenProcessMemoryExceeds80MB() {
        let store = SessionStore()
        store.processMemoryLimitBytes = 10_000_000_000
        for i in 0..<150 {
            let snap = HTTPExchangeSnapshot(
                id: UUID(),
                startedAt: 1_700_000_000 + TimeInterval(i),
                method: "GET",
                url: "https://api.example.com/item/\(i)",
                host: "api.example.com",
                responseStatus: 200,
                requestHeaders: "GET /item/\(i) HTTP/1.1",
                requestBody: Data(),
                responseBody: Data(repeating: 0x41, count: 1024)
            )
            store.ingest(snap)
        }
        #expect(store.sessions.count == 150)

        // Simulate process footprint exceeding 80 MB
        store.processMemoryLimitBytes = 80 * 1024 * 1024
        store.enforceMemoryBudget(simulatedProcessBytes: 90 * 1024 * 1024)
        #expect(store.sessions.count < 150)
        #expect(store.sessions.last?.responseBody == nil)
    }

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

    @Test func sslMITMDecryptsWhitelistedHostAndCapturesRequestAndResponse() async throws {
        let originPort = 19890
        let proxyPort = 19891

        let root = try CertificateAuthority.generateRootCA()
        let issuer = SynchronousCertificateIssuer()
        issuer.installRoot(root)
        let originLeaf = try issuer.leafMaterial(for: "127.0.0.1")
        let originSSL = try HTTPSMITMConnector.makeServerSSLContext(material: originLeaf)

        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { try? group.syncShutdownGracefully() }

        final class MockOriginHandler: ChannelInboundHandler, @unchecked Sendable {
            typealias InboundIn = ByteBuffer
            typealias OutboundOut = ByteBuffer
            private var acc = Data()
            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                var buf = unwrapInboundIn(data)
                if let bytes = buf.readBytes(length: buf.readableBytes) {
                    acc.append(contentsOf: bytes)
                }
                if acc.range(of: Data("\r\n\r\n".utf8)) != nil {
                    let body = "{\"decrypted\":true,\"secret\":\"christmas2026\"}"
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nSet-Cookie: session=abc123; Path=/\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    let out = context.channel.allocator.buffer(string: resp)
                    context.writeAndFlush(wrapOutboundOut(out)).whenComplete { _ in
                        context.close(promise: nil)
                    }
                }
            }
        }

        let originServer = try await ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    try ch.pipeline.syncOperations.addHandler(NIOSSLServerHandler(context: originSSL))
                    try ch.pipeline.syncOperations.addHandler(MockOriginHandler())
                }
            }
            .bind(host: "127.0.0.1", port: originPort)
            .get()
        defer { try? originServer.close().wait() }

        actor Box {
            var items: [HTTPExchangeSnapshot] = []
            func add(_ s: HTTPExchangeSnapshot) { items.append(s) }
            func all() -> [HTTPExchangeSnapshot] { items }
        }
        let box = Box()

        let service = HTTPProxyService()
        let callbacks = ProxyRuntimeCallbacks(
            onHTTPExchange: { snap in Task { await box.add(snap) } },
            onCONNECT: { _, _, _, _, _, _ in },
            onRemoteClientConnected: { _ in },
            onRemoteClientDisconnected: { _ in },
            mapLocalRules: { [] },
            mapRemoteRules: { [] },
            sslSettings: {
                var s = SSLProxySettings()
                s.isEnabled = true
                s.interceptAllHosts = false
                s.includedHosts = ["127.0.0.1"]
                s.interceptRemoteDevices = false
                return s
            },
            leafCertificate: { host in try issuer.leafMaterial(for: host) },
            blockListSettings: { BlockListSnapshot() },
            rewriteRules: { [] },
            rewriteEnabled: { false },
            throttleSettings: { .off },
            shouldBreakRequest: { _ in false },
            shouldBreakResponse: { _ in false },
            awaitBreakpoint: { _ in BreakpointDecision(action: .forward, modifiedData: nil) }
        )

        try await service.start(
            configuration: HTTPProxyConfiguration(listenHost: "127.0.0.1", listenPort: proxyPort),
            callbacks: callbacks
        )
        try await Task.sleep(for: .milliseconds(100))

        let clientSSL = try HTTPSMITMConnector.makeClientSSLContext()
        final class MITMTestClientHandler: ChannelInboundHandler, @unchecked Sendable {
            typealias InboundIn = ByteBuffer
            typealias OutboundOut = ByteBuffer
            private let originPort: Int
            private let clientSSL: NIOSSLContext
            private let onResponse: @Sendable (String) -> Void
            private var phase = 0
            private var responseText = ""

            init(originPort: Int, clientSSL: NIOSSLContext, onResponse: @escaping @Sendable (String) -> Void) {
                self.originPort = originPort
                self.clientSSL = clientSSL
                self.onResponse = onResponse
            }

            func channelActive(context: ChannelHandlerContext) {
                let connectReq = "CONNECT 127.0.0.1:\(originPort) HTTP/1.1\r\nHost: 127.0.0.1:\(originPort)\r\n\r\n"
                context.writeAndFlush(wrapOutboundOut(context.channel.allocator.buffer(string: connectReq)), promise: nil)
            }

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                var buf = unwrapInboundIn(data)
                let text = buf.readString(length: buf.readableBytes) ?? ""
                if phase == 0, text.contains("200"),
                   let sslHandler = try? NIOSSLClientHandler(context: clientSSL, serverHostname: nil) {
                    phase = 1
                    context.pipeline.addHandler(sslHandler, position: .first).whenSuccess {
                        let reqBody = "{\"ping\":\"pong\"}"
                        let httpReq = "POST /api/verify?token=ok HTTP/1.1\r\nHost: 127.0.0.1:\(self.originPort)\r\nCookie: client=1\r\nContent-Type: application/json\r\nContent-Length: \(reqBody.utf8.count)\r\nConnection: close\r\n\r\n\(reqBody)"
                        context.writeAndFlush(self.wrapOutboundOut(context.channel.allocator.buffer(string: httpReq)), promise: nil)
                    }
                } else if phase == 1 {
                    responseText += text
                    if responseText.contains("christmas2026") {
                        let out = responseText
                        context.close(promise: nil)
                        onResponse(out)
                    }
                }
            }

            func channelInactive(context: ChannelHandlerContext) {
                onResponse(responseText)
            }
        }

        let responseStr: String = try await withCheckedThrowingContinuation { cont in
            var resumed = false
            let lock = NSLock()
            @Sendable func finish(_ val: String) {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: val)
            }
            let _ = ClientBootstrap(group: group)
                .channelInitializer { ch in
                    ch.eventLoop.makeCompletedFuture {
                        try ch.pipeline.syncOperations.addHandler(
                            MITMTestClientHandler(originPort: originPort, clientSSL: clientSSL) { res in
                                finish(res)
                            }
                        )
                    }
                }
                .connect(host: "127.0.0.1", port: proxyPort)
            group.next().scheduleTask(in: .seconds(5)) {
                finish("TIMEOUT")
            }
        }

        try await Task.sleep(for: .milliseconds(250))
        await service.stop()

        #expect(responseStr.contains("christmas2026"))
        let captured = await box.all()
        let decrypted = try #require(captured.first { $0.wasDecryptedHTTPS })
        #expect(decrypted.responseStatus == 200)
        #expect(String(decoding: decrypted.requestBody, as: UTF8.self).contains("\"ping\":\"pong\""))
        #expect(String(decoding: decrypted.responseBody ?? Data(), as: UTF8.self).contains("christmas2026"))
        #expect(BodyFormatting.parseQueryParams(from: decrypted.url).contains { $0.name == "token" && $0.value == "ok" })
        #expect(BodyFormatting.parseResponseCookies(from: decrypted.responseHeaders ?? "").contains { $0.name == "session" && $0.value == "abc123" })
    }

    @Test func connectTunnelRelaysBytesWithoutDroppingEarlyUpstreamData() async throws {
        let originPort = 19892
        let proxyPort = 19893
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { try? group.syncShutdownGracefully() }

        final class EchoServerHandler: ChannelInboundHandler, @unchecked Sendable {
            typealias InboundIn = ByteBuffer
            typealias OutboundOut = ByteBuffer
            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                var buf = unwrapInboundIn(data)
                let text = buf.readString(length: buf.readableBytes) ?? ""
                let reply = "ECHO:\(text)"
                context.writeAndFlush(wrapOutboundOut(context.channel.allocator.buffer(string: reply)), promise: nil)
            }
        }

        let originServer = try await ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    try ch.pipeline.syncOperations.addHandler(EchoServerHandler())
                }
            }
            .bind(host: "127.0.0.1", port: originPort)
            .get()
        defer { try? originServer.close().wait() }

        let service = HTTPProxyService()
        try await service.start(
            configuration: HTTPProxyConfiguration(listenHost: "127.0.0.1", listenPort: proxyPort),
            callbacks: .noop
        )
        try await Task.sleep(for: .milliseconds(100))

        final class TunnelClientHandler: ChannelInboundHandler, @unchecked Sendable {
            typealias InboundIn = ByteBuffer
            typealias OutboundOut = ByteBuffer
            private let originPort: Int
            private let onEcho: @Sendable (String) -> Void
            private var phase = 0
            private var received = ""

            init(originPort: Int, onEcho: @escaping @Sendable (String) -> Void) {
                self.originPort = originPort
                self.onEcho = onEcho
            }

            func channelActive(context: ChannelHandlerContext) {
                let req = "CONNECT 127.0.0.1:\(originPort) HTTP/1.1\r\nHost: 127.0.0.1:\(originPort)\r\n\r\n"
                context.writeAndFlush(wrapOutboundOut(context.channel.allocator.buffer(string: req)), promise: nil)
            }

            func channelRead(context: ChannelHandlerContext, data: NIOAny) {
                var buf = unwrapInboundIn(data)
                let text = buf.readString(length: buf.readableBytes) ?? ""
                if phase == 0, text.contains("200") {
                    phase = 1
                    context.writeAndFlush(wrapOutboundOut(context.channel.allocator.buffer(string: "HELLO_TUNNEL")), promise: nil)
                } else if phase == 1 {
                    received += text
                    if received.contains("ECHO:HELLO_TUNNEL") {
                        let out = received
                        context.close(promise: nil)
                        onEcho(out)
                    }
                }
            }
        }

        let echoed: String = try await withCheckedThrowingContinuation { cont in
            var resumed = false
            let lock = NSLock()
            @Sendable func finish(_ val: String) {
                lock.lock()
                defer { lock.unlock() }
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: val)
            }
            let _ = ClientBootstrap(group: group)
                .channelInitializer { ch in
                    ch.eventLoop.makeCompletedFuture {
                        try ch.pipeline.syncOperations.addHandler(TunnelClientHandler(originPort: originPort) { finish($0) })
                    }
                }
                .connect(host: "127.0.0.1", port: proxyPort)
            group.next().scheduleTask(in: .seconds(4)) { finish("TIMEOUT") }
        }

        await service.stop()
        #expect(echoed.contains("ECHO:HELLO_TUNNEL"))
    }
}
