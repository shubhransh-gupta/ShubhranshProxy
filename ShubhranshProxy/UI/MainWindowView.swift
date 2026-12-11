//
//  MainWindowView.swift
//  ShubhranshProxy
//  Created by Shubhransh Gupta
//

import SwiftUI

struct MainWindowView: View {
    @Environment(AppState.self) private var appState
    @State private var showSetup = false
    @State private var showBreakpointSheet = false

    var body: some View {
        @Bindable var state = appState
        mainContent
            .navigationTitle("ShubhranshProxy")
            .toolbar { ProxyToolbar(showSetup: $showSetup) }
            .sheet(isPresented: $state.showMappingToolsSheet) {
                NavigationStack {
                    MappingToolsView(appState: state)
                }
                .frame(minWidth: 680, minHeight: 620)
            }
            .onChange(of: state.showMappingToolsSheet) { _, isPresented in
                if !isPresented {
                    state.syncMappingMailboxes()
                }
            }
            .sheet(isPresented: $showSetup) {
                SetupGuideView()
                    .frame(minWidth: 760, minHeight: 720)
            }
            .sheet(isPresented: $showBreakpointSheet) {
                BreakpointSheetView(appState: state)
            }
            .onChange(of: appState.features.breakpoints.pending.count) { _, count in
                showBreakpointSheet = count > 0
            }
    }

    private var mainContent: some View {
        @Bindable var state = appState
        return VStack(spacing: 0) {
            CaptureControlStrip(showSetup: $showSetup)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            Divider()
            HSplitView {
                ProxySidebarView()
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 420)
                CaptureWorkspaceView()
                    .frame(minWidth: 680, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .alert("Trust ShubhranshProxy Root Certificate?", isPresented: $state.showCertTrustPrompt) {
            Button("Install & Trust") {
                Task {
                    try? await appState.tls.installRootCertificate()
                    appState.syncSSLMailboxes()
                }
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("To decrypt HTTPS traffic on this Mac, install and trust the ShubhranshProxy Root CA in your Keychain.")
        }
    }
}
