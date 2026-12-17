//
//  AuthTokenWatchdog.swift
//  ShubhranshProxy
//
//  Diagnoses 401/403 auth failures (expired JWT exp vs request timestamp, missing auth)
//  and discovers the latest fresh Bearer/access_token from newer 2xx sessions for 1-click replay.
//

import Foundation

struct AuthDiagnosis: Equatable {
    let isAuthFailure: Bool
    let reason: String
    let tokenExpiryTimestamp: TimeInterval?
    let latestFreshToken: String?

    var canReplayWithFreshToken: Bool {
        latestFreshToken != nil
    }
}

enum AuthTokenWatchdog {
    static func diagnose(session: ProxySession, allSessions: [ProxySession]) -> AuthDiagnosis? {
        guard let status = session.responseStatus, status == 401 || status == 403 else {
            return nil
        }

        let currentToken = extractBearerToken(fromHeaders: session.requestHeaders)
        var expiryTS: TimeInterval?
        var reason: String

        if let token = currentToken {
            if let exp = jwtExpiry(token: token) {
                expiryTS = exp
                let diff = session.startedAt - exp
                if diff > 0 {
                    reason = "Bearer JWT expired \(Int(diff))s before this request was sent."
                } else {
                    reason = "Bearer JWT was valid at send time (expires in \(Int(-diff))s) — server rejected scope or signature."
                }
            } else {
                reason = "Bearer token sent (opaque/non-JWT) — rejected with HTTP \(status)."
            }
        } else {
            reason = "No Authorization Bearer header found on this \(status) request."
        }

        let fresh = findLatestFreshToken(afterOrDifferentFrom: currentToken, in: allSessions)
        return AuthDiagnosis(
            isAuthFailure: true,
            reason: reason,
            tokenExpiryTimestamp: expiryTS,
            latestFreshToken: fresh
        )
    }

    static func replayedCURL(for session: ProxySession, freshToken: String) -> String {
        let baseCURL = HARExporter.exportCURL(session: session)
        let pattern = #"-H\s+'Authorization:\s*[^']*'"#
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
           regex.firstMatch(in: baseCURL, range: NSRange(baseCURL.startIndex..., in: baseCURL)) != nil {
            let range = NSRange(baseCURL.startIndex..., in: baseCURL)
            return regex.stringByReplacingMatches(
                in: baseCURL,
                range: range,
                withTemplate: "-H 'Authorization: Bearer \(freshToken)'"
            )
        }
        return "\(baseCURL) -H 'Authorization: Bearer \(freshToken)'"
    }

    static func extractBearerToken(fromHeaders headers: String) -> String? {
        for pair in BodyFormatting.parseHeaderPairs(from: headers) {
            if pair.name.caseInsensitiveCompare("Authorization") == .orderedSame {
                let val = pair.value.trimmingCharacters(in: .whitespaces)
                if val.lowercased().hasPrefix("bearer ") {
                    return String(val.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }

    static func jwtExpiry(token: String) -> TimeInterval? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? Double else {
            return nil
        }
        return exp
    }

    static func findLatestFreshToken(afterOrDifferentFrom oldToken: String?, in sessions: [ProxySession]) -> String? {
        for s in sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            // 1. Check JSON response body for access_token / token on 2xx responses
            if let status = s.responseStatus, (200..<300).contains(status),
               let body = s.responseBody,
               let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                for key in ["access_token", "accessToken", "id_token", "token"] {
                    if let tok = obj[key] as? String, !tok.isEmpty, tok != oldToken {
                        return tok
                    }
                }
            }
            // 2. Check Authorization Bearer header on 2xx requests
            if let status = s.responseStatus, (200..<300).contains(status),
               let tok = extractBearerToken(fromHeaders: s.requestHeaders),
               tok != oldToken {
                return tok
            }
        }
        return nil
    }
}
