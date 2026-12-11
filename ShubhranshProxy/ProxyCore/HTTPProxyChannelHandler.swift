//
//  HTTPProxyChannelHandler.swift
//  ShubhranshProxy — ProxyCore
//  Created by Shubhransh Gupta
//
//  Per-client TCP connection: HTTP forward, Map Local (HTTP), CONNECT tunnel, traffic recording.
//

import Foundation
import NIOCore
import NIOPosix
import NIOSSL

/// Handles one browser → proxy connection.
final class HTTPProxyChannelHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    private static let maxAccumulatorBytes = 16 * 1024 * 1024
    private static let maxPostConnectBytes = 2 * 1024 * 1024

    private var accumulator = Data()
    /// Bytes the client sends after CONNECT 200 while upstream / MITM is still being set up.
    private var postConnectBuffer = Data()
    private var isBufferingPostConnect = false
    private var clientAppName: String?
    private var clientIPAddress: String?
    private let group: MultiThreadedEventLoopGroup
    private let clientBootstrap: ClientBootstrap
    private let callbacks: ProxyRuntimeCallbacks

    init(group: MultiThreadedEventLoopGroup, callbacks: ProxyRuntimeCallbacks) {
        self.group = group
        self.callbacks = callbacks
        self.clientBootstrap = ClientBootstrap(group: group)
            .channelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeSucceededFuture(())
            }
    }

    func channelActive(context: ChannelHandlerContext) {
        if let ip = ClientAddressResolver.ipAddress(for: context.channel),
           !ClientAddressResolver.isLoopback(ip) {
            callbacks.onRemoteClientConnected(ip)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        accumulator.removeAll(keepingCapacity: false)
        postConnectBuffer.removeAll(keepingCapacity: false)
        if let ip = ClientAddressResolver.ipAddress(for: context.channel),
           !ClientAddressResolver.isLoopback(ip) {
            callbacks.onRemoteClientDisconnected(ip)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        accumulator.removeAll(keepingCapacity: false)
        postConnectBuffer.removeAll(keepingCapacity: false)
        context.close(promise: nil)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buf = unwrapInboundIn(data)
        guard let bytes = buf.readBytes(length: buf.readableBytes), !bytes.isEmpty else { return }

        if isBufferingPostConnect {
            if postConnectBuffer.count + bytes.count > Self.maxPostConnectBytes {
                postConnectBuffer.removeAll(keepingCapacity: false)
                context.close(promise: nil)
                return
            }
            postConnectBuffer.append(contentsOf: bytes)
            return
        }

        if accumulator.count + bytes.count > Self.maxAccumulatorBytes {
            accumulator.removeAll(keepingCapacity: false)
            sendSimpleError(context: context, text: "413 Payload Too Large")
            context.close(promise: nil)
            return
        }
        accumulator.append(contentsOf: bytes)
        do {
            while true {
                var working = accumulator
                guard let parsed = try RawHTTPRequestParse.parseIfComplete(buffer: &working) else {
                    accumulator = working
                    return
                }
                accumulator = working
                try handleParsed(parsed, clientContext: context)
            }
        } catch {
            sendSimpleError(context: context, text: "ShubhranshProxy: \(error)")
            context.close(promise: nil)
        }
    }

    private func handleParsed(_ request: ParsedInboundRequest, clientContext: ChannelHandlerContext) throws {
        let (host, port) = try HTTPProxyTargetResolver.hostPort(for: request)
        if request.isConnect {
            handleConnect(request: request, host: host, port: port, clientContext: clientContext)
        } else {
            try forwardHTTP(request: request, host: host, port: port, clientContext: clientContext)
        }
    }

    private func resolvedClientAppName(for channel: Channel) -> String? {
        if let clientAppName { return clientAppName }
        let name = ClientProcessResolver.appName(for: channel)
        clientAppName = name
        return name
    }

    private func resolvedClientIPAddress(for channel: Channel) -> String? {
        if let clientIPAddress { return clientIPAddress }
        let ip = ClientAddressResolver.ipAddress(for: channel)
        clientIPAddress = ip
        return ip
    }

    private func beginPostConnectBuffering() {
        if !accumulator.isEmpty {
            postConnectBuffer.append(accumulator)
            accumulator = Data()
        }
        isBufferingPostConnect = true
    }

    private func takePostConnectBuffer() -> Data {
        isBufferingPostConnect = false
        let buffered = postConnectBuffer
        postConnectBuffer = Data()
        return buffered
    }

    private func handleConnect(
        request: ParsedInboundRequest,
        host: String,
        port: Int,
        clientContext: ChannelHandlerContext
    ) {
        let clientChannel = clientContext.channel
        let clientApp = resolvedClientAppName(for: clientChannel)
        let clientIP = resolvedClientIPAddress(for: clientChannel)
        let connectHeaders = HTTPMessageHeaders.headerBlock(from: request.raw)
        let settings = callbacks.sslSettings()
        if settings.shouldIntercept(host: host, clientIPAddress: clientIP) {
            handleConnectMITM(
                request: request,
                host: host,
                port: port,
                clientContext: clientContext,
                clientAppName: clientApp,
                clientIPAddress: clientIP,
                connectHeaders: connectHeaders
            )
            return
        }

        handleConnectTunnel(
            request: request,
            host: host,
            port: port,
            clientContext: clientContext,
            clientAppName: clientApp,
            clientIPAddress: clientIP,
            connectHeaders: connectHeaders
        )
    }

    /// Passthrough CONNECT tunnel — browsers work even when HTTPS is not decrypted (Proxyman-style).
    private func handleConnectTunnel(
        request: ParsedInboundRequest,
        host: String,
        port: Int,
        clientContext: ChannelHandlerContext,
        clientAppName: String?,
        clientIPAddress: String?,
        connectHeaders: String
    ) {
        let clientChannel = clientContext.channel
        beginPostConnectBuffering()

        var respBuf = clientChannel.allocator.buffer(string: "HTTP/1.1 200 Connection Established\r\n\r\n")
        clientContext.writeAndFlush(wrapOutboundOut(respBuf), promise: nil)

        clientBootstrap.connect(host: host, port: port).flatMap { upstream in
            self.callbacks.onCONNECT(
                request.target, true, nil, clientAppName, clientIPAddress, connectHeaders
            )
            // Attach relay handlers BEFORE flushing buffered ClientHello so early upstream
            // ServerHello bytes are never dropped.
            return clientContext.pipeline.removeHandler(self).flatMap { _ in
                clientChannel.pipeline.addHandler(PeerRelayHandler(peer: upstream)).flatMap { _ in
                    upstream.pipeline.addHandler(PeerRelayHandler(peer: clientChannel)).flatMap { _ in
                        let pending = self.takePostConnectBuffer()
                        guard !pending.isEmpty else {
                            return upstream.eventLoop.makeSucceededFuture(())
                        }
                        let buf = upstream.allocator.buffer(bytes: pending)
                        return upstream.writeAndFlush(buf)
                    }
                }
            }
        }.whenFailure { err in
            _ = self.takePostConnectBuffer()
            self.callbacks.onCONNECT(
                request.target, false, err.localizedDescription, clientAppName, clientIPAddress, connectHeaders
            )
            clientChannel.close(promise: nil)
        }
    }

    private func handleConnectMITM(
        request: ParsedInboundRequest,
        host: String,
        port: Int,
        clientContext: ChannelHandlerContext,
        clientAppName: String?,
        clientIPAddress: String?,
        connectHeaders: String
    ) {
        let clientChannel = clientContext.channel
        let cb = callbacks
        beginPostConnectBuffering()
        do {
            let material = try cb.leafCertificate(host)
            let serverContext = try HTTPSMITMConnector.makeServerSSLContext(material: material)
            let clientSSLContext = try HTTPSMITMConnector.makeClientSSLContext()

            var respBuf = clientChannel.allocator.buffer(string: "HTTP/1.1 200 Connection Established\r\n\r\n")
            clientContext.writeAndFlush(wrapOutboundOut(respBuf), promise: nil)

            clientContext.pipeline.removeHandler(self).flatMap { _ in
                clientContext.pipeline.addHandler(NIOSSLServerHandler(context: serverContext))
            }.flatMap { _ in
                clientContext.pipeline.addHandler(
                    MITMClientErrorHandler(
                        host: host,
                        clientIPAddress: clientIPAddress,
                        callbacks: cb
                    )
                )
            }.flatMap { _ in
                clientContext.pipeline.addHandler(
                    MITMHTTPChannelHandler(
                        host: host,
                        port: port,
                        group: self.group,
                        callbacks: cb,
                        clientSSLContext: clientSSLContext,
                        clientAppName: clientAppName,
                        clientIPAddress: clientIPAddress
                    )
                )
            }.flatMap { _ in
                let pending = self.takePostConnectBuffer()
                guard !pending.isEmpty else {
                    return clientContext.eventLoop.makeSucceededFuture(())
                }
                let buf = clientChannel.allocator.buffer(bytes: pending)
                clientChannel.pipeline.fireChannelRead(NIOAny(buf))
                clientChannel.pipeline.fireChannelReadComplete()
                return clientContext.eventLoop.makeSucceededFuture(())
            }.whenFailure { err in
                _ = self.takePostConnectBuffer()
                cb.onCONNECT(
                    request.target, false, err.localizedDescription, clientAppName, clientIPAddress, connectHeaders
                )
                clientChannel.close(promise: nil)
            }
        } catch {
            handleConnectTunnel(
                request: request,
                host: host,
                port: port,
                clientContext: clientContext,
                clientAppName: clientAppName,
                clientIPAddress: clientIPAddress,
                connectHeaders: connectHeaders
            )
        }
    }

    private func forwardHTTP(
        request: ParsedInboundRequest,
        host: String,
        port: Int,
        clientContext: ChannelHandlerContext
    ) throws {
        if handleBuiltInOnboardingIfMatched(request: request, host: host, clientContext: clientContext) {
            return
        }
        let fullURL = HTTPProxyURLBuilder.fullURL(request: request, host: host, port: port)
        let clientApp = resolvedClientAppName(for: clientContext.channel)
        let clientIP = resolvedClientIPAddress(for: clientContext.channel)
        ProxyFeaturePipeline.forward(
            .init(
                request: request,
                host: host,
                port: port,
                fullURL: fullURL,
                exchangeID: UUID(),
                startedAt: Date().timeIntervalSince1970,
                wasDecryptedHTTPS: false,
                clientAppName: clientApp,
                clientIPAddress: clientIP,
                clientChannel: clientContext.channel,
                clientContext: clientContext,
                group: group,
                clientBootstrap: clientBootstrap,
                callbacks: callbacks
            )
        )
    }

    private func handleBuiltInOnboardingIfMatched(
        request: ParsedInboundRequest,
        host: String,
        clientContext: ChannelHandlerContext
    ) -> Bool {
        let lowerHost = host.lowercased()
        let rawTarget = request.target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.target
        let parsedPath = URL(string: rawTarget)?.path
        let path = (parsedPath?.isEmpty == false ? parsedPath : nil) ?? rawTarget
        let isOnboardingDomain = lowerHost == "shubhransh.proxy" || lowerHost == "proxy.shubhransh" || lowerHost == "chls.pro"
        let isLocalCertPath = path == "/ssl" || path == "/cert" || path == "/ca.cer" || path == "/ca.pem"
        let isDirectProxyHit = isOnboardingDomain || (isLocalCertPath && (lowerHost == "127.0.0.1" || lowerHost == "localhost" || ClientAddressResolver.isPrivateLAN(lowerHost)))

        guard isDirectProxyHit else { return false }

        if path == "/ca.cer" || path == "/ssl" || path == "/cert" || (isOnboardingDomain && path.hasSuffix(".cer")) {
            if let der = callbacks.rootCACertificateDER() {
                var header = "HTTP/1.1 200 OK\r\n"
                header += "Content-Type: application/x-x509-ca-cert\r\n"
                header += "Content-Disposition: attachment; filename=\"ShubhranshProxyRootCA.cer\"\r\n"
                header += "Content-Length: \(der.count)\r\n"
                header += "Connection: close\r\n\r\n"
                var buf = clientContext.channel.allocator.buffer(capacity: header.utf8.count + der.count)
                buf.writeString(header)
                buf.writeBytes(der)
                clientContext.writeAndFlush(wrapOutboundOut(buf)).whenComplete { _ in
                    clientContext.close(promise: nil)
                }
                return true
            }
        }

        let html = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width,initial-scale=1">
          <title>ShubhranshProxy — Device Setup</title>
          <style>
            body{margin:0;font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#0d1025;color:#f5f7ff;padding:24px;}
            .card{max-width:520px;margin:24px auto;background:rgba(255,255,255,0.08);border:1px solid rgba(255,255,255,0.16);border-radius:20px;padding:24px;backdrop-filter:blur(16px);}
            h1{margin:0 0 8px;font-size:22px;} p{color:rgba(245,247,255,0.75);line-height:1.5;}
            .btn{display:block;text-align:center;background:linear-gradient(135deg,#5f61ed,#006fff);color:#fff;text-decoration:none;font-weight:600;padding:14px 18px;border-radius:12px;margin:18px 0;}
            ol{padding-left:20px;color:rgba(245,247,255,0.85);line-height:1.6;}
          </style>
        </head>
        <body>
          <div class="card">
            <h1>ShubhranshProxy Root CA</h1>
            <p>Install this certificate on your iPhone, iPad, or Android device to decrypt HTTPS traffic.</p>
            <a class="btn" href="http://shubhransh.proxy/ca.cer">Download Root Certificate (.cer)</a>
            <ol>
              <li><strong>iOS:</strong> Open <em>Settings → General → VPN &amp; Device Management</em> and install the profile.</li>
              <li><strong>iOS Trust:</strong> Open <em>Settings → General → About → Certificate Trust Settings</em> and enable full trust for <strong>ShubhranshProxy Root CA</strong>.</li>
              <li><strong>Android:</strong> Open <em>Settings → Security → Encryption &amp; credentials → Install a certificate → CA certificate</em> and select the downloaded file.</li>
            </ol>
          </div>
        </body>
        </html>
        """
        let payload = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
        let buf = clientContext.channel.allocator.buffer(string: payload)
        clientContext.writeAndFlush(wrapOutboundOut(buf)).whenComplete { _ in
            clientContext.close(promise: nil)
        }
        return true
    }

    private func sendSimpleError(context: ChannelHandlerContext, text: String) {
        let body = "<html><body><pre>\(text)</pre></body></html>"
        let payload =
            "HTTP/1.1 502 Bad Gateway\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        var buf = context.channel.allocator.buffer(string: payload)
        context.writeAndFlush(wrapOutboundOut(buf), promise: nil)
    }
}
