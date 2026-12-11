//
//  ProxyToolbar.swift
//  ShubhranshProxy
//  Created by Shubhransh Gupta
//

import SwiftUI

struct ProxyToolbar: ToolbarContent {
    @Environment(AppState.self) private var appState
    @Binding var showSetup: Bool

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                appState.returnToCaptureHome()
            } label: {
                Label("Capture", systemImage: "list.bullet.rectangle")
            }
            .help("Return to session list")
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 8) {
                Circle()
                    .fill(appState.isRunning ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)

                Text(appState.isRunning ? "Listening :\(String(appState.listenPort))" : "Stopped")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(appState.isRunning ? .primary : .secondary)

                Text("·")
                    .foregroundStyle(.tertiary)

                Image(systemName: appState.tls.sslProxyingEnabled && appState.tls.rootCertificateTrusted ? "lock.open.fill" : "lock.slash")
                    .font(.caption2)
                    .foregroundStyle(appState.tls.sslProxyingEnabled && appState.tls.rootCertificateTrusted ? .green : .orange)

                Text(appState.tls.sslProxyingEnabled && appState.tls.rootCertificateTrusted ? "SSL On" : "SSL Off")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)

                if !appState.remoteDeviceIPs.isEmpty {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Label("\(appState.remoteDeviceIPs.count)", systemImage: "iphone")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.mint)
                }
            }
            .padding(.horizontal, 8)
            .help(appState.detailedCaptureStatus)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await appState.toggleProxy() }
            } label: {
                Label(
                    appState.isRunning ? "Stop" : "Start",
                    systemImage: appState.isRunning ? "stop.circle.fill" : "play.circle.fill"
                )
            }
            .tint(appState.isRunning ? .red : .accentColor)
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .help(appState.isRunning ? "Stop capture (⌘⇧R)" : "Start capture (⌘⇧R)")
        }
    }
}
