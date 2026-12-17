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
    case aiStream = "AI Stream"
    case waterfall = "Waterfall"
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
    enum SearchPane: Hashable {
        case request
        case response
    }

    @Environment(AppState.self) private var appState
    let selectedSessionId: UUID?
    @State private var tab: InspectorTab = .content
    @State private var requestMode: RequestContentMode = .json
    @State private var responseMode: ResponseContentMode = .json
    @State private var requestSearch: String = ""
    @State private var responseSearch: String = ""
    @State private var isRequestSearchVisible = false
    @State private var isResponseSearchVisible = false
    @State private var requestMatchIndex = 0
    @State private var responseMatchIndex = 0
    @State private var activeSearchPane: SearchPane = .response
    @FocusState private var focusedSearch: SearchPane?
    @State private var keyMonitor: Any?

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
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
        .onReceive(NotificationCenter.default.publisher(for: .shubhranshProxyFind)) { _ in
            guard tab == .content else { return }
            if activeSearchPane == .request {
                isRequestSearchVisible = true
                focusedSearch = .request
            } else {
                isResponseSearchVisible = true
                focusedSearch = .response
            }
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasFindModifier = (flags.contains(.command) || flags.contains(.control))
                && !flags.contains(.option)
                && !flags.contains(.shift)
            let isFKey = event.keyCode == 3 || event.charactersIgnoringModifiers?.lowercased() == "f"
            if hasFindModifier && isFKey && tab == .content {
                Task { @MainActor in
                    if activeSearchPane == .request {
                        isRequestSearchVisible = true
                        focusedSearch = .request
                    } else {
                        isResponseSearchVisible = true
                        focusedSearch = .response
                    }
                }
                return nil
            }
            if event.keyCode == 53, (isRequestSearchVisible || isResponseSearchVisible) { // Escape
                Task { @MainActor in
                    if focusedSearch == .request || (!isResponseSearchVisible && isRequestSearchVisible) {
                        isRequestSearchVisible = false
                        requestSearch = ""
                        requestMatchIndex = 0
                    } else {
                        isResponseSearchVisible = false
                        responseSearch = ""
                        responseMatchIndex = 0
                    }
                    focusedSearch = nil
                }
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func resetInspectorState(for session: ProxySession) {
        tab = .content
        requestSearch = ""
        responseSearch = ""
        isRequestSearchVisible = false
        isResponseSearchVisible = false
        requestMatchIndex = 0
        responseMatchIndex = 0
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
        let totalMatches = requestMatchCount(for: s)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Request", systemImage: "arrow.up.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)

                Spacer()

                Button {
                    activeSearchPane = .request
                    isRequestSearchVisible.toggle()
                    if isRequestSearchVisible {
                        focusedSearch = .request
                    } else {
                        requestSearch = ""
                        requestMatchIndex = 0
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Search request (⌃F / ⌘F)")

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
            .background(Color(nsColor: .windowBackgroundColor))
            .zIndex(1)

            if isRequestSearchVisible {
                searchBar(
                    text: $requestSearch,
                    placeholder: "Search request (Enter for next)…",
                    matchIndex: $requestMatchIndex,
                    totalMatches: totalMatches,
                    pane: .request
                ) {
                    isRequestSearchVisible = false
                    requestSearch = ""
                    requestMatchIndex = 0
                }
            }
            Divider()

            if requestUsesCodeEditor(s) {
                CodeFoldingTextView(
                    text: formattedRequestString(s),
                    isJSON: requestMode == .json || requestMode == .jsonText,
                    searchQuery: requestSearch,
                    activeMatchIndex: requestMatchIndex,
                    onActivatePane: { activeSearchPane = .request }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        requestBodyContent(s)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: requestMatchIndex) { _, newIndex in
                        if !requestSearch.isEmpty, totalMatches > 0 {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                proxy.scrollTo("req-match-\(newIndex)", anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { activeSearchPane = .request }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in activeSearchPane = .request })
    }

    private func responsePane(_ s: ProxySession) -> some View {
        let totalMatches = responseMatchCount(for: s)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Response", systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)

                Spacer()

                Button {
                    activeSearchPane = .response
                    isResponseSearchVisible.toggle()
                    if isResponseSearchVisible {
                        focusedSearch = .response
                    } else {
                        responseSearch = ""
                        responseMatchIndex = 0
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("Search response (⌃F / ⌘F)")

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
            .background(Color(nsColor: .windowBackgroundColor))
            .zIndex(1)

            if isResponseSearchVisible {
                searchBar(
                    text: $responseSearch,
                    placeholder: "Search response (Enter for next)…",
                    matchIndex: $responseMatchIndex,
                    totalMatches: totalMatches,
                    pane: .response
                ) {
                    isResponseSearchVisible = false
                    responseSearch = ""
                    responseMatchIndex = 0
                }
            }
            Divider()

            if let body = s.responseBody, responseUsesCodeEditor(s, body: body) {
                CodeFoldingTextView(
                    text: formattedResponseString(s, body: body),
                    isJSON: responseMode == .json || responseMode == .jsonText,
                    searchQuery: responseSearch,
                    activeMatchIndex: responseMatchIndex,
                    onActivatePane: { activeSearchPane = .response }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        responseBodyContent(s)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: responseMatchIndex) { _, newIndex in
                        if !responseSearch.isEmpty, totalMatches > 0 {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                proxy.scrollTo("res-match-\(newIndex)", anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { activeSearchPane = .response }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in activeSearchPane = .response })
    }

    private func requestUsesCodeEditor(_ s: ProxySession) -> Bool {
        guard !s.requestBody.isEmpty else { return false }
        switch requestMode {
        case .json, .jsonText, .text, .hex:
            return true
        case .queryParams, .headers, .cookies:
            return false
        }
    }

    private func responseUsesCodeEditor(_ s: ProxySession, body: Data) -> Bool {
        guard s.errorMessage == nil, !s.isCONNECT, !body.isEmpty else { return false }
        switch responseMode {
        case .json, .jsonText, .text, .hex:
            return true
        case .preview:
            return !BodyFormatting.looksLikeHTML(body, mime: s.mimeType)
        case .headers, .cookies:
            return false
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
                highlightedMonoBlock(text, query: requestSearch, activeIndex: requestMatchIndex, idPrefix: "req-match")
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
                } else {
                    HStack(spacing: 8) {
                        Label("SSL Decryption enabled for \(s.host) — new requests will be decrypted", systemImage: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                        Button("Disable") {
                            appState.removeDecryptHost(s.host)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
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
                    highlightedMonoBlock(formattedResponseString(s, body: body), query: responseSearch, activeIndex: responseMatchIndex, idPrefix: "res-match")
                } else {
                    Text("(empty response body)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .json, .jsonText, .text, .hex:
                if let body = s.responseBody, !body.isEmpty {
                    highlightedMonoBlock(formattedResponseString(s, body: body), query: responseSearch, activeIndex: responseMatchIndex, idPrefix: "res-match")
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

    private func searchBar(
        text: Binding<String>,
        placeholder: String,
        matchIndex: Binding<Int>,
        totalMatches: Int,
        pane: SearchPane,
        onClose: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption2)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.caption)
                .focused($focusedSearch, equals: pane)
                .onChange(of: text.wrappedValue) { _, _ in
                    matchIndex.wrappedValue = 0
                }
                .onSubmit {
                    guard totalMatches > 0 else { return }
                    matchIndex.wrappedValue = (matchIndex.wrappedValue + 1) % totalMatches
                }
            if !text.wrappedValue.isEmpty {
                Text(totalMatches > 0 ? "\(min(matchIndex.wrappedValue + 1, totalMatches)) / \(totalMatches)" : "0 / 0")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(totalMatches > 0 ? .green : .secondary)

                Button {
                    guard totalMatches > 0 else { return }
                    matchIndex.wrappedValue = (matchIndex.wrappedValue - 1 + totalMatches) % totalMatches
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .disabled(totalMatches == 0)

                Button {
                    guard totalMatches > 0 else { return }
                    matchIndex.wrappedValue = (matchIndex.wrappedValue + 1) % totalMatches
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .disabled(totalMatches == 0)
            }
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor))
        .zIndex(1)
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

    @ViewBuilder
    private func highlightedMonoBlock(_ text: String, query: String, activeIndex: Int, idPrefix: String) -> some View {
        if query.isEmpty {
            monoBlock(text)
        } else {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var runningMatchCount = 0
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    let lineMatches = countMatches(of: query, in: line)
                    let startIdx = runningMatchCount
                    let _ = (runningMatchCount += lineMatches)
                    let attr = highlightedLine(line, query: query, startMatchIndex: startIdx, activeIndex: activeIndex)
                    Text(attr)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(
                            (startIdx..<(startIdx + lineMatches)).contains(activeIndex)
                                ? "\(idPrefix)-\(activeIndex)"
                                : "\(idPrefix)-line-\(startIdx)"
                        )
                }
            }
        }
    }

    private func highlightedLine(
        _ line: String,
        query: String,
        startMatchIndex: Int,
        activeIndex: Int
    ) -> AttributedString {
        var attributed = AttributedString(line)
        var currentMatch = startMatchIndex
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart..<attributed.endIndex].range(of: query, options: .caseInsensitive) {
            let isActive = currentMatch == activeIndex
            attributed[range].backgroundColor = isActive ? .orange.opacity(0.75) : .yellow.opacity(0.35)
            attributed[range].foregroundColor = .primary
            currentMatch += 1
            searchStart = range.upperBound
        }
        return attributed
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
        case .aiStream:
            aiStreamTab(s)
        case .waterfall:
            waterfallTab(s)
        }
    }

    @ViewBuilder
    private func waterfallTab(_ s: ProxySession) -> some View {
        let report = FlowWaterfallAnalyzer.analyzeBurst(around: s, in: appState.sessions.sessions)
        if report.entries.isEmpty {
            ContentUnavailableView(
                "No Waterfall Burst",
                systemImage: "chart.bar.xaxis",
                description: Text("Select an HTTP/HTTPS request to visualize its 3s action burst and critical-path bottleneck.")
            )
            .frame(maxWidth: .infinity, minHeight: 180)
        } else {
            let total = max(1.0, report.totalWallClockMs)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Screen Burst Waterfall (\(report.entries.count) requests)", systemImage: "chart.bar.xaxis")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text(String(format: "Critical Path: %.0f ms", report.totalWallClockMs))
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.orange)
                }

                ForEach(report.entries) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.method)
                                .font(.caption2.monospaced().weight(.bold))
                            Text(entry.label)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if entry.isCriticalPathBottleneck {
                                Text("Bottleneck")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.red.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.red)
                            }
                            Text(String(format: "+%.0fms · %.0fms", entry.offsetMs, entry.durationMs))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            let w = max(1.0, geo.size.width)
                            let startX = CGFloat(entry.offsetMs / total) * w
                            let barW = max(4.0, CGFloat(entry.durationMs / total) * w)
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.secondary.opacity(0.12))
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(entry.isCriticalPathBottleneck ? Color.red.opacity(0.8) : Color.accentColor.opacity(0.75))
                                    .frame(width: min(barW, max(4.0, w - startX)))
                                    .offset(x: min(startX, max(0, w - 4.0)))
                            }
                        }
                        .frame(height: 8)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    @ViewBuilder
    private func aiStreamTab(_ s: ProxySession) -> some View {
        let summary = SSEStreamInspector.parse(
            body: s.responseBody ?? Data(),
            mimeType: s.mimeType,
            durationMs: s.durationMs
        )
        if !summary.isSSE {
            ContentUnavailableView(
                "Not an SSE / LLM Stream",
                systemImage: "waveform.path.ecg",
                description: Text("Select a text/event-stream response (OpenAI, Anthropic, Gemini, or custom SSE) to view reassembled tokens and throughput metrics.")
            )
            .frame(maxWidth: .infinity, minHeight: 180)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if let provider = summary.provider {
                        Text(provider)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                    }
                    if let model = summary.model {
                        Text(model)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(summary.events.count) events")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let tps = summary.tokensPerSecond {
                        Text(String(format: "%.1f tok/s", tps))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    if let total = summary.totalTokens {
                        Text("\(total) tokens")
                            .font(.caption.monospaced())
                    }
                    if let cost = summary.estimatedCostUSD {
                        Text(String(format: "$%.5f", cost))
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                    }
                }

                if !summary.assembledText.isEmpty {
                    HStack {
                        Text("Reassembled Output").font(.caption.weight(.semibold))
                        Spacer()
                        Button("Copy Output") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(summary.assembledText, forType: .string)
                        }
                        .controlSize(.small)
                    }
                    monoBlock(summary.assembledText)
                }

                DisclosureGroup("Raw SSE Events (\(summary.events.count))") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(summary.events) { ev in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("#\(ev.id + 1) \(ev.eventType ?? "message")")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(ev.data)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                            Divider()
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.caption.weight(.semibold))
            }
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

            let perfFindings = PerformanceDoctor.analyze(session: s, allSessions: appState.sessions.sessions)
            if !perfFindings.isEmpty {
                Divider().padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Performance Doctor (\(perfFindings.count))", systemImage: "stethoscope")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(perfFindings) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.caption.weight(.semibold))
                            Text(f.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            let leakFindings = SecretLeakScanner.scan(session: s)
            if !leakFindings.isEmpty {
                Divider().padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Privacy & Secret Audit (\(leakFindings.count))", systemImage: "lock.trianglebadge.exclamationmark.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    ForEach(leakFindings) { item in
                        HStack(spacing: 8) {
                            Text(item.severity.rawValue)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(item.severity == .critical ? .red : .orange)
                            Text(item.category)
                                .font(.caption.weight(.semibold))
                            Text("\(item.location): \(item.maskedPreview)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if let drift = SchemaDriftDetector.compare(current: s, against: appState.sessions.sessions) {
                Divider().padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: drift.hasBreakingChanges ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(drift.hasBreakingChanges ? .red : .green)
                        Text(drift.items.isEmpty ? "Schema Drift: Matches baseline" : "Schema Drift (\(drift.items.count) changes)")
                            .font(.caption.weight(.semibold))
                    }
                    ForEach(drift.items) { item in
                        HStack(spacing: 8) {
                            Text(item.kind)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(item.severity == .breaking ? .red : .blue)
                            Text(item.path)
                                .font(.caption.monospaced())
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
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
        if let diag = AuthTokenWatchdog.diagnose(session: s, allSessions: appState.sessions.sessions), !appState.streamSafeMode {
            VStack(alignment: .leading, spacing: 8) {
                Label("Auth Watchdog (HTTP \(s.responseStatus ?? 401))", systemImage: "exclamationmark.shield.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                Text(diag.reason)
                    .font(.callout)
                if let fresh = diag.latestFreshToken {
                    HStack(spacing: 8) {
                        Button("Copy cURL with Latest Fresh Token") {
                            let cmd = AuthTokenWatchdog.replayedCURL(for: s, freshToken: fresh)
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }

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
