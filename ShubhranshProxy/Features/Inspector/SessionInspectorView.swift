//
//  SessionInspectorView.swift — Charles/Proxyman-style bottom inspector panel
//
//  Created by Shubhransh Gupta
//

import AppKit
import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case content = "Content"
    case summary = "Summary"
    case headers = "Headers"
    case jwt = "JWT X-Ray"
    var id: String { rawValue }
}

enum RequestContentMode: String, CaseIterable, Identifiable {
    case json = "JSON"
    case jsonText = "JSON Text"
    case queryParams = "Query Params"
    case headers = "Headers"
    case cookies = "Cookies"
    case text = "Text"
    case hex = "Hex"
    var id: String { rawValue }
}

enum ResponseContentMode: String, CaseIterable, Identifiable {
    case json = "JSON"
    case jsonText = "JSON Text"
    case text = "Text"
    case headers = "Headers"
    case cookies = "Cookies"
    case preview = "Preview"
    case hex = "Hex"
    var id: String { rawValue }
}

struct SessionInspectorView: View {
    @Environment(AppState.self) private var appState
    let selectedSessionId: UUID?
    @State private var tab: InspectorTab = .content
    @State private var requestMode: RequestContentMode = .json
    @State private var responseMode: ResponseContentMode = .json
    @State private var requestSearch: String = ""
    @State private var responseSearch: String = ""

    private var session: ProxySession? {
        appState.sessions.session(id: selectedSessionId)
    }

    var body: some View {
        Group {
            if let session {
                inspectorContent(for: session)
                    .id(session.id)
            } else {
                ContentUnavailableView(
                    "No Selection",
                    systemImage: "magnifyingglass",
                    description: Text("Select a request above to inspect request and response.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func inspectorContent(for session: ProxySession) -> some View {
        VStack(spacing: 0) {
            inspectorHeader(session)
            Divider()
            Picker("Panel", selection: $tab) {
                ForEach(InspectorTab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if tab == .content {
                contentSplitTab(session)
            } else {
                ScrollView {
                    tabContent(session)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(.background)
        .onAppear {
            resetInspectorState(for: session)
        }
    }

    private func resetInspectorState(for session: ProxySession) {
        tab = .content
        requestSearch = ""
        responseSearch = ""
        applySuggestedFormats(session)
    }

    private func inspectorHeader(_ s: ProxySession) -> some View {
        HStack(spacing: 10) {
            Text(s.method)
                .font(.caption.bold().monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 4))

            Text(APITrafficCatalog.pathWithoutQuery(from: s.url))
                .font(.callout)
                .lineLimit(1)

            if let status = s.responseStatus {
                Text("\(status)")
                    .font(.caption.bold().monospaced())
                    .foregroundStyle(statusColor(status))
            }

            if s.wasDecryptedHTTPS {
                Label("SSL Decrypted", systemImage: "lock.open.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.green)
            }

            Spacer()

            if appState.sessionsForTable.count > 1,
               let idx = appState.sessionsForTable.firstIndex(where: { $0.id == s.id }) {
                HStack(spacing: 4) {
                    Button {
                        let prev = appState.sessionsForTable[max(0, idx - 1)]
                        appState.sessions.selectedSessionId = prev.id
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(idx == 0)

                    Text("\(idx + 1)/\(appState.sessionsForTable.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button {
                        let next = appState.sessionsForTable[min(appState.sessionsForTable.count - 1, idx + 1)]
                        appState.sessions.selectedSessionId = next.id
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(idx >= appState.sessionsForTable.count - 1)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.quaternary.opacity(0.45), in: Capsule())
            }

            if let ms = s.durationMs {
                Text(String(format: "%.0f ms", ms))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let size = s.responseSize {
                Text(byteLabel(size))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Charles-style Vertical Split Content Mode

    private func contentSplitTab(_ s: ProxySession) -> some View {
        VSplitView {
            requestPane(s)
                .frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity)
            responsePane(s)
                .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity)
        }
    }

    private func requestPane(_ s: ProxySession) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Request", systemImage: "arrow.up.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)

                Spacer()

                Picker("Request View", selection: $requestMode) {
                    ForEach(RequestContentMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar.opacity(0.6))

            searchBar(text: $requestSearch, placeholder: "Search request…", matchCount: requestMatchCount(for: s))
            Divider()

            ScrollView {
                requestBodyContent(s)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func responsePane(_ s: ProxySession) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Response", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)

                Spacer()

                Picker("Response View", selection: $responseMode) {
                    ForEach(ResponseContentMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar.opacity(0.6))

            searchBar(text: $responseSearch, placeholder: "Search response…", matchCount: responseMatchCount(for: s))
            Divider()

            ScrollView {
                responseBodyContent(s)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func requestBodyContent(_ s: ProxySession) -> some View {
        switch requestMode {
        case .queryParams:
            let params = BodyFormatting.parseQueryParams(from: s.url)
            keyValueTable(params, emptyMessage: "No query parameters in URL.", query: requestSearch)
        case .headers:
            let rawHeaders = appState.streamSafeMode ? JWTInspector.redactHeaders(s.requestHeaders) : s.requestHeaders
            let pairs = BodyFormatting.parseHeaderPairs(from: rawHeaders)
            keyValueTable(pairs, emptyMessage: "No request headers.", query: requestSearch)
        case .cookies:
            let rawHeaders = appState.streamSafeMode ? JWTInspector.redactHeaders(s.requestHeaders) : s.requestHeaders
            let cookies = BodyFormatting.parseRequestCookies(from: rawHeaders)
            keyValueTable(cookies, emptyMessage: "No cookies sent in request.", query: requestSearch)
        case .json, .jsonText, .text, .hex:
            if s.requestBody.isEmpty {
                Text("(empty request body)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let text = formattedRequestString(s)
                highlightedMonoBlock(text, query: requestSearch)
            }
        }
    }

    @ViewBuilder
    private func responseBodyContent(_ s: ProxySession) -> some View {
        if let err = s.errorMessage {
            Text(err)
                .font(.callout)
                .foregroundStyle(.red)
        } else if s.isCONNECT {
            VStack(alignment: .leading, spacing: 10) {
                Text(
                    s.responseStatus == 200
                        ? "Encrypted HTTPS tunnel (status 200). Whitelist this host for SSL decryption to inspect request and response contents."
                        : "CONNECT tunnel — enable SSL Proxying for this host to inspect HTTPS."
                )
                .font(.callout)
                .foregroundStyle(.secondary)

                if !appState.isDecryptEnabled(for: s.host) {
                    Button {
                        appState.addDecryptHost(s.host)
                    } label: {
                        Label("Decrypt HTTPS for \(s.host)", systemImage: "lock.open.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        } else {
            switch responseMode {
            case .headers:
                let rawHeaders = s.responseHeaders.map { appState.streamSafeMode ? JWTInspector.redactHeaders($0) : $0 } ?? ""
                let pairs = BodyFormatting.parseHeaderPairs(from: rawHeaders)
                keyValueTable(pairs, emptyMessage: "No response headers.", query: responseSearch)
            case .cookies:
                let rawHeaders = s.responseHeaders.map { appState.streamSafeMode ? JWTInspector.redactHeaders($0) : $0 } ?? ""
                let cookies = BodyFormatting.parseResponseCookies(from: rawHeaders)
                keyValueTable(cookies, emptyMessage: "No Set-Cookie headers in response.", query: responseSearch)
            case .preview:
                if let body = s.responseBody, !body.isEmpty, BodyFormatting.looksLikeHTML(body, mime: s.mimeType) {
                    HTMLPreviewView(html: BodyFormatting.displayText(body), baseURL: baseURL(from: s.url))
                        .frame(minHeight: 200, maxHeight: 340)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                } else if let body = s.responseBody, !body.isEmpty {
                    highlightedMonoBlock(formattedResponseString(s, body: body), query: responseSearch)
                } else {
                    Text("(empty response body)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .json, .jsonText, .text, .hex:
                if let body = s.responseBody, !body.isEmpty {
                    highlightedMonoBlock(formattedResponseString(s, body: body), query: responseSearch)
                } else if s.responseStatus != nil {
                    Text("Response received with no body (status \(s.statusLabel)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Waiting for response…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func formattedRequestString(_ s: ProxySession) -> String {
        let raw: String
        switch requestMode {
        case .json:
            raw = BodyFormatting.jsonModeDisplay(s.requestBody)
        case .jsonText:
            raw = BodyFormatting.rawJSONText(s.requestBody)
        case .text:
            raw = BodyFormatting.displayText(s.requestBody)
        case .hex:
            return BodyFormatting.hexDump(s.requestBody)
        case .queryParams, .headers, .cookies:
            raw = ""
        }
        return appState.streamSafeMode ? JWTInspector.redactBodyText(raw) : raw
    }

    private func formattedResponseString(_ s: ProxySession, body: Data) -> String {
        let raw: String
        switch responseMode {
        case .json:
            raw = BodyFormatting.jsonModeDisplay(body)
        case .jsonText:
            raw = BodyFormatting.rawJSONText(body)
        case .text, .preview:
            raw = BodyFormatting.displayText(body)
        case .hex:
            return BodyFormatting.hexDump(body)
        case .headers, .cookies:
            raw = ""
        }
        return appState.streamSafeMode ? JWTInspector.redactBodyText(raw) : raw
    }

    private func searchBar(text: Binding<String>, placeholder: String, matchCount: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption2)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.caption)
            if !text.wrappedValue.isEmpty {
                Text("\(matchCount) match\(matchCount == 1 ? "" : "es")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(matchCount > 0 ? .green : .secondary)
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func requestMatchCount(for s: ProxySession) -> Int {
        guard !requestSearch.isEmpty else { return 0 }
        let target: String
        switch requestMode {
        case .queryParams:
            target = BodyFormatting.parseQueryParams(from: s.url).map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
        case .headers:
            target = s.requestHeaders
        case .cookies:
            target = BodyFormatting.parseRequestCookies(from: s.requestHeaders).map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
        case .json, .jsonText, .text, .hex:
            target = formattedRequestString(s)
        }
        return countMatches(of: requestSearch, in: target)
    }

    private func responseMatchCount(for s: ProxySession) -> Int {
        guard !responseSearch.isEmpty else { return 0 }
        let target: String
        switch responseMode {
        case .headers:
            target = s.responseHeaders ?? ""
        case .cookies:
            target = BodyFormatting.parseResponseCookies(from: s.responseHeaders ?? "").map { "\($0.name)=\($0.value)" }.joined(separator: "\n")
        case .json, .jsonText, .text, .preview, .hex:
            target = s.responseBody.map { formattedResponseString(s, body: $0) } ?? ""
        }
        return countMatches(of: responseSearch, in: target)
    }

    private func countMatches(of query: String, in text: String) -> Int {
        guard !query.isEmpty, !text.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: query, options: .caseInsensitive, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }

    @ViewBuilder
    private func keyValueTable(_ pairs: [(name: String, value: String)], emptyMessage: String, query: String) -> some View {
        let filtered = query.isEmpty
            ? pairs
            : pairs.filter {
                $0.name.localizedCaseInsensitiveContains(query) || $0.value.localizedCaseInsensitiveContains(query)
            }
        if filtered.isEmpty {
            Text(pairs.isEmpty ? emptyMessage : "No matches for \"\(query)\".")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, pair in
                    GridRow {
                        Text(pair.name)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Text(pair.value)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                }
            }
        }
    }

    private func highlightedMonoBlock(_ text: String, query: String) -> some View {
        var attributed = AttributedString(text)
        if !query.isEmpty {
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart..<attributed.endIndex].range(of: query, options: .caseInsensitive) {
                attributed[range].backgroundColor = .yellow.opacity(0.45)
                attributed[range].foregroundColor = .primary
                searchStart = range.upperBound
            }
        }
        return Text(attributed)
            .font(.system(.footnote, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Other Tabs

    @ViewBuilder
    private func tabContent(_ s: ProxySession) -> some View {
        switch tab {
        case .content:
            EmptyView()
        case .summary:
            summaryTab(s)
        case .headers:
            headersTab(s)
        case .jwt:
            jwtTab(s)
        }
    }

    private func summaryTab(_ s: ProxySession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("URL", value: s.url)
            LabeledContent("Host", value: s.host)
            if let mime = s.mimeType { LabeledContent("MIME", value: mime) }
            if let app = s.clientAppName { LabeledContent("Client App", value: app) }
            if let ip = s.clientIPAddress { LabeledContent("Client IP", value: ip) }
            if s.wasDecryptedHTTPS { Label("HTTPS (decrypted)", systemImage: "lock.open.fill").foregroundStyle(.green) }
            if s.wasMappedLocal { Label("Map Local", systemImage: "doc.on.doc").foregroundStyle(.orange) }
            if s.wasMappedRemote { Label("Map Remote", systemImage: "arrow.triangle.swap").foregroundStyle(.blue) }
        }
        .font(.callout)
    }

    private func headersTab(_ s: ProxySession) -> some View {
        let reqHeaders = appState.streamSafeMode ? JWTInspector.redactHeaders(s.requestHeaders) : s.requestHeaders
        let resHeaders = s.responseHeaders.map { appState.streamSafeMode ? JWTInspector.redactHeaders($0) : $0 }
        return VStack(alignment: .leading, spacing: 12) {
            if appState.streamSafeMode {
                Label("Stream-Safe Mode active — sensitive headers redacted", systemImage: "eye.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Text("Request").font(.caption.weight(.semibold))
            monoBlock(reqHeaders)
            Text("Response").font(.caption.weight(.semibold))
            if let h = resHeaders { monoBlock(h) } else { Text("(none)").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder
    private func jwtTab(_ s: ProxySession) -> some View {
        let jwts = JWTInspector.extractJWTs(from: s)
        if appState.streamSafeMode {
            Label("Stream-Safe Mode is active — JWT payloads are hidden while screen sharing.", systemImage: "eye.slash.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        } else if jwts.isEmpty {
            ContentUnavailableView(
                "No JWT Detected",
                systemImage: "key.slash",
                description: Text("No JSON Web Tokens were found in headers or bodies for this exchange.")
            )
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(jwts) { jwt in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(jwt.source, systemImage: "key.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.indigo)
                            Spacer()
                            if let expiry = jwt.expirySummary {
                                Text(expiry)
                                    .font(.caption.bold().monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background((jwt.isExpired ? Color.red : Color.green).opacity(0.16))
                                    .foregroundStyle(jwt.isExpired ? .red : .green)
                                    .clipShape(Capsule())
                            }
                        }
                        if let sub = jwt.subject {
                            LabeledContent("Subject (sub)", value: sub).font(.caption)
                        }
                        if let iss = jwt.issuer {
                            LabeledContent("Issuer (iss)", value: iss).font(.caption)
                        }
                        Text("Payload").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        monoBlock(jwt.payloadJSON)
                        Text("Header").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        monoBlock(jwt.headerJSON)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func monoBlock(_ text: String) -> some View {
        Text(text)
            .font(.system(.footnote, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func applySuggestedFormats(_ s: ProxySession) {
        if let mime = s.mimeType?.lowercased() {
            if mime.contains("json") {
                responseMode = .json
            } else if mime.contains("html") {
                responseMode = .preview
            } else {
                responseMode = .text
            }
        } else if let body = s.responseBody, BodyFormatting.looksLikeJSON(body) {
            responseMode = .json
        } else {
            responseMode = .text
        }

        if BodyFormatting.looksLikeJSON(s.requestBody) {
            requestMode = .json
        } else if !BodyFormatting.parseQueryParams(from: s.url).isEmpty {
            requestMode = .queryParams
        } else {
            requestMode = .text
        }
    }

    private func statusColor(_ code: Int) -> Color {
        switch code {
        case 200..<300: .green
        case 400..<500: .orange
        case 500...: .red
        default: .primary
        }
    }

    private func byteLabel(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        return String(format: "%.1f KB", Double(n) / 1024)
    }

    private func baseURL(from urlString: String?) -> URL? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = (components.path as NSString).deletingLastPathComponent
        if components.path.isEmpty { components.path = "/" }
        return components.url
    }
}
