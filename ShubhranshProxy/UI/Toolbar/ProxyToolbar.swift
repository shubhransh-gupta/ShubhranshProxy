//
//  ProxyToolbar.swift
//  ShubhranshProxy
//  Created by Shubhransh Gupta
//
//  Supplementary toolbar — primary controls live in CaptureControlStrip (always visible in-window).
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
                Image(systemName: appState.isRunning ? "antenna.radiowaves.left.and.right" : "pause.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.isRunning ? .green : .secondary)

                Text(appState.isRunning ? ":\(String(appState.listenPort))" : "Stopped")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(appState.isRunning ? .primary : .secondary)

                Divider().frame(height: 11)

                Image(systemName: appState.tls.sslProxyingEnabled && appState.tls.rootCertificateTrusted ? "lock.open.fill" : "lock.slash")
                    .font(.caption2)
                    .foregroundStyle(appState.tls.sslProxyingEnabled && appState.tls.rootCertificateTrusted ? .green : .orange)
                    .help(appState.tls.sslProxyingEnabled ? "SSL Decryption On" : "SSL Decryption Off")

                if !appState.remoteDeviceIPs.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "iphone")
                            .font(.caption2)
                        Text("\(appState.remoteDeviceIPs.count)")
                            .font(.caption2.monospacedDigit())
                    }
                    .foregroundStyle(.mint)
                    .help("Connected mobile devices: \(appState.remoteDeviceIPs.joined(separator: ", "))")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: .capsule)
            .help(appState.detailedCaptureStatus)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await appState.toggleProxy() }
            } label: {
                Label(appState.isRunning ? "Stop" : "Start", systemImage: appState.isRunning ? "stop.circle.fill" : "play.circle.fill")
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .help(appState.isRunning ? "Stop capture" : "Start capture")
        }
    }
}
