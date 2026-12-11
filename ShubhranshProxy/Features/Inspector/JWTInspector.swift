//
//  JWTInspector.swift
//  ShubhranshProxy — Features/Inspector
//  Created by Shubhransh Gupta
//

import Foundation

struct DecodedJWT: Sendable, Identifiable {
    let id = UUID()
    let source: String
    let rawToken: String
    let headerJSON: String
    let payloadJSON: String
    let expiresAt: Date?
    let issuedAt: Date?
    let subject: String?
    let issuer: String?

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt < Date()
    }

    var expirySummary: String? {
        guard let expiresAt else { return nil }
        let delta = expiresAt.timeIntervalSinceNow
        if delta <= 0 {
            let ago = Int(abs(delta))
            return "Expired \(formatInterval(ago)) ago"
        }
        return "Expires in \(formatInterval(Int(delta)))"
    }

    private func formatInterval(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        if seconds < 86400 { return "\(seconds / 3600)h \((seconds % 3600) / 60)m" }
        return "\(seconds / 86400)d \((seconds % 86400) / 3600)h"
    }
}

enum JWTInspector {
    /// Extracts and decodes all JWTs found in request/response headers or bodies.
    static func extractJWTs(from session: ProxySession) -> [DecodedJWT] {
        var found: [DecodedJWT] = []
        var seenTokens = Set<String>()

        func scan(_ text: String, source: String) {
            // Match standard 3-segment base64url JWTs: header.payload.signature
            let pattern = #"[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let token = String(text[swiftRange])
                guard !seenTokens.contains(token), let decoded = decode(token: token, source: source) else { continue }
                seenTokens.insert(token)
                found.append(decoded)
            }
        }

        scan(session.requestHeaders, source: "Request Headers")
        if let resHeaders = session.responseHeaders {
            scan(resHeaders, source: "Response Headers")
        }
        if !session.requestBody.isEmpty, session.requestBody.count <= 256 * 1024 {
            scan(String(decoding: session.requestBody, as: UTF8.self), source: "Request Body")
        }
        if let resBody = session.responseBody, !resBody.isEmpty, resBody.count <= 256 * 1024 {
            scan(String(decoding: resBody, as: UTF8.self), source: "Response Body")
        }
        return found
    }

    static func decode(token: String, source: String) -> DecodedJWT? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let headerData = base64URLDecode(String(parts[0])),
              let payloadData = base64URLDecode(String(parts[1])),
              let headerObj = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let headerPretty = prettyJSON(headerObj),
              let payloadPretty = prettyJSON(payloadObj)
        else { return nil }

        let exp = (payloadObj["exp"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
        let iat = (payloadObj["iat"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
        let sub = payloadObj["sub"] as? String
        let iss = payloadObj["iss"] as? String

        return DecodedJWT(
            source: source,
            rawToken: token,
            headerJSON: headerPretty,
            payloadJSON: payloadPretty,
            expiresAt: exp,
            issuedAt: iat,
            subject: sub,
            issuer: iss
        )
    }

    /// Redacts sensitive headers & bearer tokens when Stream-Safe Privacy Mode is active.
    static func redactHeaders(_ headerBlock: String) -> String {
        let sensitivePrefixes = [
            "authorization:", "proxy-authorization:", "cookie:", "set-cookie:",
            "x-api-key:", "x-auth-token:", "x-access-token:", "x-session-token:"
        ]
        return headerBlock
            .split(separator: "\r\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let lower = line.lowercased()
                for prefix in sensitivePrefixes where lower.hasPrefix(prefix) {
                    if let colon = line.firstIndex(of: ":") {
                        let name = line[..<colon]
                        return "\(name): •••••••• [REDACTED]"
                    }
                }
                return String(line)
            }
            .joined(separator: "\r\n")
    }

    /// Redacts sensitive JSON keys when Stream-Safe Privacy Mode is active.
    static func redactBodyText(_ text: String) -> String {
        let pattern = #"(?i)("?(?:password|passwd|secret|token|access_token|refresh_token|id_token|api_key|apiKey|private_key|authorization)"?\s*:\s*")([^"]+)(")"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1••••••••$3")
    }

    private static func base64URLDecode(_ input: String) -> Data? {
        var b64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }

    private static func prettyJSON(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}
