//
//  HTMLReportExporter.swift
//  ShubhranshProxy
//
//  Exports captured traffic as a single-file, zero-install interactive HTML bug report
//  with automatic Stream-Safe redaction of sensitive headers.
//

import Foundation

enum HTMLReportExporter {
    private struct ReportEntry: Encodable {
        let method: String
        let url: String
        let host: String
        let status: Int?
        let durationMs: Double?
        let requestHeaders: String
        let requestBody: String
        let responseHeaders: String
        let responseBody: String
    }

    static func exportHTML(sessions: [ProxySession], redactSensitive: Bool = true) -> String {
        let entries: [ReportEntry] = sessions.map { s in
            let reqH = redactSensitive ? JWTInspector.redactHeaders(s.requestHeaders) : s.requestHeaders
            let resH = (s.responseHeaders.map { redactSensitive ? JWTInspector.redactHeaders($0) : $0 }) ?? ""
            let reqB = BodyFormatting.displayText(s.requestBody)
            let resB = s.responseBody.map { BodyFormatting.displayText($0) } ?? ""
            return ReportEntry(
                method: s.method,
                url: s.url,
                host: s.host,
                status: s.responseStatus,
                durationMs: s.durationMs,
                requestHeaders: reqH,
                requestBody: reqB,
                responseHeaders: resH,
                responseBody: resB
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let jsonData = (try? encoder.encode(entries)) ?? Data("[]".utf8)
        let jsonLiteral = (String(data: jsonData, encoding: .utf8) ?? "[]")
            .replacingOccurrences(of: "</", with: "<\\/")

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <title>ShubhranshProxy Shareable Bug Report</title>
        <style>
          *{box-sizing:border-box}
          body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;background:#0f1117;color:#eef1f7;font-size:13px;height:100vh;display:flex;flex-direction:column}
          header{padding:10px 16px;background:#161922;border-bottom:1px solid rgba(255,255,255,.1);display:flex;justify-content:space-between;align-items:center}
          .badge{background:rgba(34,197,94,.18);color:#4ade80;padding:3px 9px;border-radius:999px;font-size:11px;font-weight:600}
          .wrap{display:grid;grid-template-columns:340px 1fr;flex:1;min-height:0}
          .list{border-right:1px solid rgba(255,255,255,.1);overflow-y:auto;background:#161922}
          .filter{width:100%;padding:8px 10px;border:0;border-bottom:1px solid rgba(255,255,255,.1);background:#1c202b;color:#eef1f7;outline:none}
          .row{padding:8px 12px;border-bottom:1px solid rgba(255,255,255,.05);cursor:pointer}
          .row:hover{background:rgba(255,255,255,.05)}
          .row.active{background:rgba(59,130,246,.22)}
          .split{display:grid;grid-template-rows:1fr 1fr;min-height:0;height:100%}
          .pane{display:flex;flex-direction:column;min-height:0;border-bottom:1px solid rgba(255,255,255,.1)}
          .pane h4{margin:0;padding:7px 12px;background:#1c202b;border-bottom:1px solid rgba(255,255,255,.1);font-size:12px}
          pre{margin:0;padding:10px 12px;overflow:auto;flex:1;font-family:"SF Mono",ui-monospace,monospace;font-size:12px;line-height:1.5;white-space:pre-wrap;word-break:break-word}
        </style>
        </head>
        <body>
        <header>
          <strong>ShubhranshProxy — Shareable Bug Report (\(sessions.count) sessions)</strong>
          <span class="badge">\(redactSensitive ? "Stream-Safe Redacted" : "Unredacted")</span>
        </header>
        <div class="wrap">
          <div class="list">
            <input class="filter" id="q" placeholder="Filter URLs..." />
            <div id="rows"></div>
          </div>
          <div class="split">
            <div class="pane"><h4 style="color:#60a5fa">Request</h4><pre id="req">Select a request on the left.</pre></div>
            <div class="pane" style="border-bottom:0"><h4 style="color:#4ade80">Response</h4><pre id="res"></pre></div>
          </div>
        </div>
        <script>
        const DATA = \(jsonLiteral);
        let cur = 0;
        function render() {
          const q = document.getElementById('q').value.toLowerCase();
          const rows = document.getElementById('rows');
          rows.innerHTML = DATA.map((s, i) => ({s, i})).filter(x => !q || x.s.url.toLowerCase().includes(q)).map(({s, i}) =>
            `<div class="row ${i===cur?'active':''}" onclick="sel(${i})"><strong>${s.method}</strong> <span>${s.status||'-'}</span><div style="color:#8b93a7;font-size:11px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${s.url}</div></div>`
          ).join('');
          if (DATA[cur]) {
            const s = DATA[cur];
            document.getElementById('req').textContent = (s.requestHeaders || '') + (s.requestBody ? '\\n\\n' + s.requestBody : '');
            document.getElementById('res').textContent = (s.responseHeaders || '') + (s.responseBody ? '\\n\\n' + s.responseBody : '');
          }
        }
        window.sel = (i) => { cur = i; render(); };
        document.getElementById('q').oninput = render;
        render();
        </script>
        </body>
        </html>
        """
    }
}
