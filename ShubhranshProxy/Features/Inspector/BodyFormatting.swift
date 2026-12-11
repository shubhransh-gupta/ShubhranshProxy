//
//  BodyFormatting.swift
//  ShubhranshProxy — Features/Inspector
//  Created by Shubhransh Gupta
//

import Foundation

enum BodyDisplayFormat: String, CaseIterable, Identifiable {
    case text = "Text"
    case json = "JSON"
    case html = "Preview"
    case hex = "Hex"
    var id: String { rawValue }

    static func choices(for mime: String?) -> [BodyDisplayFormat] {
        if let mime, mime.contains("html") {
            return [.html, .text, .json, .hex]
        }
        return [.text, .json, .hex]
    }
}

enum BodyFormatting {
    static func trimmedForJSONProbe(_ data: Data) -> Data {
        var idx = data.startIndex
        let end = data.endIndex
        while idx < end {
            let b = data[idx]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                idx = data.index(after: idx)
            } else {
                break
            }
        }
        if data.distance(from: idx, to: end) >= 3,
           data[idx] == 0xEF,
           data[data.index(after: idx)] == 0xBB,
           data[data.index(idx, offsetBy: 2)] == 0xBF {
            idx = data.index(idx, offsetBy: 3)
        }
        return data[idx..<end]
    }

    static func looksLikeJSON(_ data: Data) -> Bool {
        let probe = data.prefix(512)
        var idx = probe.startIndex
        let end = probe.endIndex
        while idx < end {
            let b = probe[idx]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                idx = probe.index(after: idx)
            } else {
                break
            }
        }
        if probe.distance(from: idx, to: end) >= 3,
           probe[idx] == 0xEF,
           probe[probe.index(after: idx)] == 0xBB,
           probe[probe.index(idx, offsetBy: 2)] == 0xBF {
            idx = probe.index(idx, offsetBy: 3)
        }
        guard idx < end else { return false }
        let c = probe[idx]
        return c == UInt8(ascii: "{") || c == UInt8(ascii: "[")
    }

    static let maxInspectorBytes = 256 * 1024

    static func utf8Text(_ data: Data) -> String {
        displayText(data)
    }

    /// Safe inspector text — caps size so large/gzip bodies do not freeze the UI.
    /// JSON bodies are pretty-printed automatically.
    static func displayText(_ data: Data, maxBytes: Int = maxInspectorBytes) -> String {
        guard !data.isEmpty else { return "" }
        if looksLikeGzip(data) {
            return "Response is gzip-compressed (\(data.count) bytes). Switch to Hex or ensure capture decoded the body."
        }
        let slice = Data(data.prefix(maxBytes))
        if looksLikeJSON(slice), let pretty = prettyJSONIfValid(slice) {
            var text = pretty
            if data.count > maxBytes {
                text += "\n\n… truncated (\(data.count) bytes total) …"
            }
            return text
        }
        var text = String(decoding: slice, as: UTF8.self)
        if data.count > maxBytes {
            text += "\n\n… truncated (\(data.count) bytes total) …"
        }
        return text
    }

    static func looksLikeGzip(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    static func prettyJSONIfValid(_ data: Data) -> String? {
        let trimmed = trimmedForJSONProbe(data)
        guard let obj = try? JSONSerialization.jsonObject(with: trimmed),
              let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return String(decoding: out, as: UTF8.self)
    }

    static func prettyJSONString(_ text: String) -> String? {
        guard let data = text.data(using: .utf8) else { return nil }
        return prettyJSONIfValid(data)
    }

    /// Pretty-prints JSON text when the MIME type is JSON or the body looks like JSON.
    static func prettyJSONIfNeeded(_ text: String, contentType: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        let isJSONMIME = contentType.lowercased().contains("json")
        let data = Data(trimmed.utf8)
        guard isJSONMIME || looksLikeJSON(data) else { return text }
        return prettyJSONString(trimmed) ?? text
    }

    static func jsonModeDisplay(_ data: Data) -> String {
        if looksLikeGzip(data) { return displayText(data) }
        let capped = Data(data.prefix(maxInspectorBytes))
        if let pretty = prettyJSONIfValid(capped) { return pretty }
        let raw = displayText(capped)
        return "Not valid JSON. Switch to Text or Hex.\n\n---\n\n\(raw.prefix(800))"
    }

    static func looksLikeHTML(_ data: Data, mime: String?) -> Bool {
        if let mime, mime.contains("html") { return true }
        let slice = data.prefix(512)
        let prefix = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return prefix.contains("<!doctype html") || prefix.contains("<html")
    }

    static func hexDump(_ data: Data, maxBytes: Int = 4096) -> String {
        let slice = data.prefix(maxBytes)
        return slice.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func rawJSONText(_ data: Data, maxBytes: Int = maxInspectorBytes) -> String {
        guard !data.isEmpty else { return "" }
        if looksLikeGzip(data) { return displayText(data, maxBytes: maxBytes) }
        let slice = Data(data.prefix(maxBytes))
        var text = String(decoding: slice, as: UTF8.self)
        if data.count > maxBytes {
            text += "\n\n… truncated (\(data.count) bytes total) …"
        }
        return text
    }

    static func parseQueryParams(from urlString: String) -> [(name: String, value: String)] {
        guard let comps = URLComponents(string: urlString), let items = comps.queryItems else { return [] }
        return items.map { ($0.name, $0.value ?? "") }
    }

    static func parseHeaderPairs(from headerBlock: String) -> [(name: String, value: String)] {
        headerBlock
            .split(separator: "\r\n")
            .dropFirst() // request/status line
            .compactMap { line -> (String, String)? in
                guard !line.isEmpty, let colon = line.firstIndex(of: ":") else { return nil }
                let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                let val = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                return (name, val)
            }
    }

    static func parseRequestCookies(from headerBlock: String) -> [(name: String, value: String)] {
        parseHeaderPairs(from: headerBlock)
            .filter { $0.name.caseInsensitiveCompare("Cookie") == .orderedSame }
            .flatMap { pair in
                pair.value.split(separator: ";").compactMap { part -> (String, String)? in
                    let trimmed = part.trimmingCharacters(in: .whitespaces)
                    guard let eq = trimmed.firstIndex(of: "=") else { return nil }
                    return (String(trimmed[..<eq]), String(trimmed[trimmed.index(after: eq)...]))
                }
            }
    }

    static func parseResponseCookies(from headerBlock: String) -> [(name: String, value: String)] {
        parseHeaderPairs(from: headerBlock)
            .filter { $0.name.caseInsensitiveCompare("Set-Cookie") == .orderedSame }
            .compactMap { pair -> (String, String)? in
                let firstPart = pair.value.split(separator: ";", maxSplits: 1).first.map(String.init) ?? pair.value
                guard let eq = firstPart.firstIndex(of: "=") else { return ("Set-Cookie", pair.value) }
                return (String(firstPart[..<eq]), String(firstPart[firstPart.index(after: eq)...]))
            }
    }
}
