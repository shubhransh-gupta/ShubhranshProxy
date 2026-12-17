//
//  SecretLeakScanner.swift
//  ShubhranshProxy
//
//  Passively scans captured URLs, headers, and bodies for leaked API keys,
//  query-string secrets, Luhn-valid credit cards, and cleartext HTTP auth headers.
//

import Foundation

enum SecretLeakSeverity: String, Equatable {
    case critical = "Critical"
    case warning = "Warning"
}

struct SecretLeakFinding: Equatable, Identifiable {
    let id: String
    let category: String
    let location: String
    let maskedPreview: String
    let severity: SecretLeakSeverity
}

enum SecretLeakScanner {
    private static let sensitiveQueryKeys: Set<String> = [
        "token", "access_token", "api_key", "apikey", "secret", "password", "passwd", "auth", "key", "client_secret"
    ]

    private static let keyPatterns: [(name: String, regex: String)] = [
        ("AWS Access Key", #"AKIA[0-9A-Z]{16}"#),
        ("Stripe Live Key", #"sk_live_[0-9a-zA-Z]{16,}"#),
        ("GitHub Token", #"gh[pousr]_[A-Za-z0-9]{20,}"#),
        ("Google API Key", #"AIza[0-9A-Za-z\-_]{30,}"#),
        ("OpenAI / Secret Key", #"\bsk-[A-Za-z0-9]{20,}"#)
    ]

    static func scan(session: ProxySession) -> [SecretLeakFinding] {
        guard !session.isCONNECT else { return [] }
        var findings: [SecretLeakFinding] = []

        // 1. Sensitive query parameters in URL
        for q in BodyFormatting.parseQueryParams(from: session.url) {
            if sensitiveQueryKeys.contains(q.name.lowercased()), !q.value.isEmpty {
                findings.append(
                    SecretLeakFinding(
                        id: "q-\(q.name)",
                        category: "Token in URL Query",
                        location: "URL ?\(q.name)=…",
                        maskedPreview: mask(q.value),
                        severity: .warning
                    )
                )
            }
        }

        // 2. Cleartext HTTP (non-localhost) sending Authorization or Cookie
        let lowerURL = session.url.lowercased()
        if lowerURL.hasPrefix("http://") && !session.host.contains("localhost") && !session.host.contains("127.0.0.1") {
            let hasAuth = BodyFormatting.parseHeaderPairs(from: session.requestHeaders)
                .contains {
                    $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
                        || $0.name.caseInsensitiveCompare("Cookie") == .orderedSame
                }
            if hasAuth {
                findings.append(
                    SecretLeakFinding(
                        id: "cleartext-auth",
                        category: "Cleartext HTTP Auth",
                        location: "Request Headers",
                        maskedPreview: "Authorization/Cookie sent over unencrypted http://",
                        severity: .critical
                    )
                )
            }
        }

        // 3. Scan Request & Response bodies for API keys and Luhn-valid credit cards
        let reqText = BodyFormatting.displayText(session.requestBody)
        let resText = session.responseBody.map { BodyFormatting.displayText($0) } ?? ""

        for (loc, text) in [("Request Body", reqText), ("Response Body", resText)] where !text.isEmpty {
            for pat in keyPatterns {
                if let match = firstRegexMatch(pat.regex, in: text) {
                    findings.append(
                        SecretLeakFinding(
                            id: "\(loc)-\(pat.name)",
                            category: pat.name,
                            location: loc,
                            maskedPreview: mask(match),
                            severity: .critical
                        )
                    )
                }
            }
            if let cc = firstLuhnCard(in: text) {
                findings.append(
                    SecretLeakFinding(
                        id: "\(loc)-cc",
                        category: "Unmasked Credit Card (PAN)",
                        location: loc,
                        maskedPreview: mask(cc),
                        severity: .critical
                    )
                )
            }
        }

        return findings
    }

    static func isValidLuhn(_ digits: String) -> Bool {
        let nums = digits.compactMap { $0.wholeNumberValue }
        guard nums.count >= 13, nums.count <= 19 else { return false }
        var sum = 0
        for (idx, digit) in nums.reversed().enumerated() {
            if idx % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    private static func firstLuhnCard(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"\b(?:\d[ -]*?){13,19}\b"#) else { return nil }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range)
            let digits = raw.filter(\.isNumber)
            if isValidLuhn(digits) {
                return digits
            }
        }
        return nil
    }

    private static func firstRegexMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return ns.substring(with: match.range)
    }

    private static func mask(_ value: String) -> String {
        guard value.count > 8 else { return String(repeating: "•", count: value.count) }
        return "\(value.prefix(4))••••\(value.suffix(4))"
    }
}
