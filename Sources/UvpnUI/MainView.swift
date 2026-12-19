// SPDX-License-Identifier: MPL-2.0
//
// UvpnUI: the main screen, as the Android app's
//
// One screen: the orb, the profile and its state, one button, then the
// profiles while idle or the session while connected, and the log.  In
// managed mode, the provider's account and tunnel instead of profiles.
//
// Copyright (C) 2026 Clavenza Srl
// Author: Antonio Quartulli <antonio@clavenza.it>

import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
import UvpnManaged
import UvpnNet

public struct MainView: View {
    @Bindable var controller: TunnelController
    var host: ProviderHost?
    var flavour: Flavour
    @State private var importing = false
    @State private var showingLog = false
    /// The screen's height, which a Mac's window takes
    @State private var height: CGFloat = 0
    @State private var answer = ""
    @State private var signIn: (url: URL, peer: String)?
    @Environment(\.openURL) private var openURL
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// @host: managed mode's, with its @flavour.
    public init(controller: TunnelController, host: ProviderHost? = nil, flavour: Flavour = .uvpn) {
        (self.controller, self.host, self.flavour) = (controller, host, flavour)
    }

    enum Phase { case noProfiles, idle, connecting, connected, disconnecting }

    var phase: Phase {
        switch controller.status.state {
        case .disconnected: controller.profiles.isEmpty ? .noProfiles : .idle
        case .connecting: .connecting
        case .connected: .connected
        case .disconnecting: .disconnecting
        }
    }

    #if os(macOS)
    /// The most the window takes: its screen's height, less a title bar;
    /// a screen taller than that scrolls in it
    static var room: CGFloat {
        (NSApp.keyWindow?.screen ?? NSScreen.main).map { $0.visibleFrame.height - 28 } ?? .greatestFiniteMagnitude
    }
    #endif

    public var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let host {
                    ManagedView(host: host, controller: controller, flavour: flavour)
                } else {
                    vanilla
                }
                Button("Show log") {
                    #if os(macOS)
                    openWindow(id: LogView.windowID)
                    #else
                    showingLog = true
                    #endif
                }
                    .buttonStyle(LinkButtonStyle(color: Theme.dim))
                    .padding(.vertical, Theme.logRoom)
            }
            .padding(.horizontal, 24)
            .padding(.top, Theme.top)
            .alert("Sign in on \(signIn?.url.host() ?? "")?",
                   isPresented: Binding(get: { signIn != nil }, set: { if !$0 { signIn = nil } }),
                   presenting: signIn) { s in
                Button("Open") { openURL(s.url) }
                Button("Cancel", role: .cancel) {}
            } message: { s in
                Text("\(s.peer.isEmpty ? "The server" : s.peer) asks you to sign in on this page, in your browser.")
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            #if os(macOS)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = min($0, Self.room) }
            #endif
        }
        #if os(macOS)
        // the window as tall as the screen in it (the app's
        // .windowResizability(.contentSize)), as wide as the user makes it;
        // a display too short for it keeps the scrolling
        .frame(minWidth: 380, maxWidth: .infinity)
        .frame(height: height > 0 ? height : nil)
        #endif
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task {
            controller.start()
            host?.start()
            #if DEBUG
            if Demo.phase == "log" {
                #if os(macOS)
                openWindow(id: LogView.windowID)
                #else
                showingLog = true
                #endif
            }
            #endif
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text]) { result in
            if case .success(let url) = result { controller.importProfile(url) }
        }
        #if !os(macOS)
        // macOS: a window of its own (LogView.windowID)
        .sheet(isPresented: $showingLog) { LogView(controller: controller) }
        #endif
        .alert("Authentication", isPresented: challengeShown) {
            if case .challenge(_, let echo) = controller.prompt?.kind, echo {
                TextField("Enter your code", text: $answer)
            } else {
                SecureField("Enter your code", text: $answer)
            }
            Button("Submit") {
                let text = answer
                answer = ""
                controller.prompt = nil
                Task { await controller.respond(text) }
            }
            Button("Cancel", role: .cancel) {
                answer = ""
                controller.prompt = nil
            }
        } message: {
            if case .challenge(let text, _) = controller.prompt?.kind { Text(text) }
        }
        .onChange(of: controller.prompt) { _, p in
            // a page to sign in on: any server can name one, the user decides
            if let p, case .url = p.kind {
                if let url = p.openableURL { signIn = (url, p.peer) }
                else { controller.error = "Refusing to open a non-web sign-in link" }
                controller.prompt = nil
            }
        }
    }

    @ViewBuilder private var vanilla: some View {
        OrbView(phase: phase == .connected ? .connected : phase == .connecting ? .connecting : .idle)
            .padding(.bottom, 16)
        Text(title).font(Theme.title).foregroundStyle(Theme.text)
            .multilineTextAlignment(.center).lineLimit(2)
        subtitle.padding(.top, 6)
        primary.padding(.top, 24)
        Group {
            switch phase {
            case .noProfiles, .idle:
                ProfilesCard(controller: controller, importing: $importing)
            case .connecting, .connected:
                ConnectionView(status: controller.status, traffic: controller.traffic)
            case .disconnecting:
                EmptyView()
            }
        }
        .padding(.top, Theme.session)
    }

    private var challengeShown: Binding<Bool> {
        Binding(get: {
            if case .challenge = controller.prompt?.kind { return true }
            return false
        }, set: { if !$0 { controller.prompt = nil } })
    }

    private var title: String {
        switch phase {
        case .noProfiles: "No profiles"
        case .idle: controller.selected ?? "No profiles"
        default: controller.status.active.isEmpty ? (controller.selected ?? "") : controller.status.active
        }
    }

    @ViewBuilder private var subtitle: some View {
        let s = controller.status
        switch phase {
        case .noProfiles:
            Text("Add a profile to connect").font(Theme.body).foregroundStyle(Theme.dim)
        case .idle:
            Text(controller.error.map { "Not connected  ·  \($0)" } ?? "Not connected")
                .font(Theme.body).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
        case .connecting:
            if s.auth != nil {
                Text("Sign-in needed").font(Theme.body).foregroundStyle(Theme.warn)
            } else {
                Busy(text: "Connecting")
            }
        case .connected:
            let up = s.peers.filter { $0.state == "up" }.count
            let since = s.uptime.map(Format.uptime)
            Text(s.peers.count > 1
                 ? (since.map { "Connected  ·  \(up) up  ·  \($0)" } ?? "Connected  ·  \(up) up")
                 : (since.map { "Connected  ·  \($0)" } ?? "Connected"))
                .font(Theme.body).foregroundStyle(Theme.dim)
        case .disconnecting:
            Busy(text: "Disconnecting")
        }
    }

    @ViewBuilder private var primary: some View {
        switch phase {
        case .noProfiles:
            Button("Add a profile…") { importing = true }.buttonStyle(PillButtonStyle(accent: true))
        case .idle:
            Button("Connect") { Task { await controller.connect() } }
                .buttonStyle(PillButtonStyle(accent: true))
        case .connecting:
            Button("Cancel") { Task { await controller.disconnect() } }
                .buttonStyle(PillButtonStyle(accent: false))
        case .connected:
            Button("Disconnect") { Task { await controller.disconnect() } }
                .buttonStyle(PillButtonStyle(accent: false))
        case .disconnecting:
            Button("Disconnecting…") {}.buttonStyle(PillButtonStyle(accent: false)).disabled(true)
        }
    }
}

/// A busy state: its text and 1 to 3 dots, a step each 400 ms.
struct Busy: View {
    var text: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { tl in
            let n = Int(tl.date.timeIntervalSinceReferenceDate / 0.4) % 3 + 1
            Text(text + String(repeating: ".", count: n) + String(repeating: " ", count: 3 - n))
                .font(Theme.body).foregroundStyle(Theme.dim).monospacedDigit()
        }
    }
}
