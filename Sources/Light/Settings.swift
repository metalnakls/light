import AppKit
import SwiftUI

@MainActor
struct LightSettings: Scene {
    let vpn: VPNController
    let health: TunnelHealth

    var body: some Scene {
        Settings {
            SettingsView(vpn: vpn, health: health)
                .resizableSettingsWindow()
                .onAppear {
                    UserDefaults.standard.set(true, forKey: "hasOpenedSettings")
                    NSApp.setActivationPolicy(.regular)
                }
                .onDisappear {
                    NSApp.setActivationPolicy(.accessory)
                }
        }
        .defaultSize(SettingsView.defaultSize)
        .windowResizability(.contentMinSize)
    }

    static func open() {
        // Invoke the Settings scene's standard Command–Comma menu command from AppKit entry points.
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: {
                  $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command
              }) else { return }
        NSApp.setActivationPolicy(.regular)
        menu.performActionForItem(at: index)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    static let defaultSize = CGSize(width: 700, height: 540)
    static let minimumSize = CGSize(width: 620, height: 460)

    @ObservedObject var vpn: VPNController
    @ObservedObject var health: TunnelHealth
    @ObservedObject private var login = LoginItem.shared
    @ObservedObject private var updates = Updates.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @AppStorage("adaptiveColor") private var adaptiveColor = false
    @AppStorage("indicatorMode") private var indicatorMode = "dot"
    @AppStorage("pulseInterval") private var pulseInterval = 20.0
    @AppStorage("pulseDuration") private var pulseDuration = 3.0
    @AppStorage("pulseEasing") private var pulseEasing = "smooth"
    @State private var captureAllowed = CGPreflightScreenCaptureAccess()
    @AppStorage("indicatorColor") private var indicatorColor = "yellow"

    var body: some View {
        Form {
            connection
            appearance
            about
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .settingsMargins()
        .softScrollEdges()
        .navigationTitle("Settings")
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.defaultSize.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, idealHeight: Self.defaultSize.height, maxHeight: .infinity)
    }

    @ViewBuilder private var connection: some View {
        Section("Startup") {
            Toggle("Launch at Login", isOn: Binding(get: { login.enabled }, set: login.setEnabled))
            if login.status == .requiresApproval {
                Text("Allow Light in Login Items to finish enabling automatic launch.").font(.caption).foregroundStyle(.secondary)
                Button("Open Login Items…") { login.openApprovalSettings() }
            }
            if let error = login.error { Text(error).foregroundStyle(.red) }
        }
        Section("VPN") {
            Picker("Profile", selection: $vpn.selectedID) {
                Text("Choose a profile").tag("")
                if !vpn.selectedID.isEmpty && !vpn.services.contains(where: { $0.id == vpn.selectedID }) {
                    Text("Unavailable profile").tag(vpn.selectedID)
                }
                ForEach(vpn.services) { service in Text(service.name).tag(service.id) }
            }
            Button("Refresh Profiles") { vpn.refreshServices() }
            LabeledContent("Status", value: vpn.state.description)
            if vpn.state == .connected { Text(health.detail).font(.caption).foregroundStyle(.secondary) }
            Text("Checks HTTPS response headers through the VPN proxy every four seconds. If the first destination misses, Light checks a second. Two failures show red.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(vpn.state == .connected || vpn.state == .connecting ? "Disconnect" : "Connect") { vpn.toggle() }
                    .disabled(![VPNState.connected, .connecting, .disconnected].contains(vpn.state))
                Button("Open Shadowrocket") { vpn.openShadowrocket() }
            }
            Text("Set up a VPN in Shadowrocket first. Light uses that existing profile and never imports your credentials.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = vpn.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }
        Section("Keyboard Shortcuts") {
            LabeledContent("Toggle VPN") {
                ShortcutRecorder(title: "Toggle VPN shortcut", combination: hotkeys.toggleKey) { hotkeys.set($0, opening: false) }.frame(width: 160)
            }
            LabeledContent("Open Shadowrocket") {
                ShortcutRecorder(title: "Open Shadowrocket shortcut", combination: hotkeys.openKey) { hotkeys.set($0, opening: true) }.frame(width: 160)
            }
            Text("Click a shortcut to record a replacement. Press Escape to cancel.").font(.caption).foregroundStyle(.secondary)
            if let error = hotkeys.error { Text(error).foregroundStyle(.red) }
        }
        Section("Controls") {
            Text("Click the dot to disconnect. Right-click it or reopen Light to return to Settings. The dot hides after macOS confirms disconnection.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var appearance: some View {
        Section("Indicator") {
            Picker("Mode", selection: $indicatorMode) {
                Text("Dot").tag("dot")
                Text("Pulse").tag("pulse")
            }.pickerStyle(.segmented)
            Picker("Connected color", selection: $indicatorColor) {
                Text("Yellow").tag("yellow")
                Text("White").tag("white")
            }
            if indicatorMode == "pulse" {
                Stepper("Pulse every \(Int(pulseInterval)) seconds", value: $pulseInterval, in: 5...60, step: 1)
                Slider(value: $pulseDuration, in: 1...5, step: 0.25) {
                    Text("Sweep duration")
                } minimumValueLabel: { Text("1s") } maximumValueLabel: { Text("5s") }
                .accessibilityValue("\(pulseDuration) seconds")
                Picker("Easing", selection: $pulseEasing) {
                    Text("Smooth").tag("smooth")
                    Text("Linear").tag("linear")
                }
                Text("Reopen Light for Settings or use your VPN shortcut between pulses.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if #available(macOS 14, *), indicatorMode != "pulse" {
                Toggle("Use white on yellow backgrounds", isOn: $adaptiveColor)
                    .onChange(of: adaptiveColor) { enabled in
                        if enabled { captureAllowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }
                    }
                Text("Optional Screen Recording permission lets Light sample a tiny area beside its dot. No images are saved or sent anywhere.")
                    .font(.caption).foregroundStyle(.secondary)
                if adaptiveColor && !captureAllowed {
                    Text("Allow Light in System Settings → Privacy & Security → Screen Recording, then reopen Light. You can also choose White above without permission.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("The indicator has no shadow. A connection failure stays red.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var about: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: Binding(get: { updates.checks }, set: updates.setChecks))
            Toggle("Download and install updates automatically", isOn: Binding(get: { updates.downloads }, set: updates.setDownloads))
                .disabled(!updates.checks)
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
            Text("Checks on launch and hourly while running. Updates come from GitHub and are verified before installation.").font(.caption).foregroundStyle(.secondary)
            if let error = updates.error { Text(error).foregroundStyle(.red) }
        }
        Section {
            LabeledContent("Light", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development")
            Text("A small light for your VPN.").foregroundStyle(.secondary)
            Link("Website and setup", destination: URL(string: "https://metalnakls.github.io/light/")!)
            Link("Source code", destination: URL(string: "https://github.com/metalnakls/light")!)
        }
    }
}

private extension View {
    @ViewBuilder func resizableSettingsWindow() -> some View {
        if #available(macOS 15.0, *) {
            windowResizeBehavior(.enabled).windowMinimizeBehavior(.enabled)
        } else {
            self
        }
    }

    @ViewBuilder func softScrollEdges() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .all) } else { self }
    }
    @ViewBuilder func settingsMargins() -> some View {
        if #available(macOS 14, *) { contentMargins(.top, 8, for: .scrollContent) } else { self }
    }
}
