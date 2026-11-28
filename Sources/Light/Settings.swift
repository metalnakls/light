import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let vpn: VPNController
    private let health: TunnelHealth

    init(vpn: VPNController, health: TunnelHealth) {
        self.vpn = vpn
        self.health = health
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 540),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Light Settings"
        window.toolbarStyle = .automatic
        window.minSize = SettingsView.minimumSize
        window.setFrameAutosaveName("LightSettings")
        window.center()
        window.delegate = self
        window.isReleasedWhenClosed = false
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    func loadContent() {
        guard let window, window.contentViewController == nil else { return }
        let previousFrame = window.frame
        let hosting = NSHostingController(rootView: SettingsView(vpn: vpn, health: health))
        // Use SwiftUI's minimum while keeping the window's current size on attachment.
        hosting.sizingOptions = .minSize
        window.contentViewController = hosting

        let minimum = SettingsView.minimumSize
        window.minSize = minimum
        var frame = previousFrame
        frame.size.width = max(frame.width, minimum.width)
        frame.size.height = max(frame.height, minimum.height)
        frame.origin.y = previousFrame.maxY - frame.height
        if window.frame != frame {
            window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: false)
        }
    }
    override func showWindow(_ sender: Any?) {
        loadContent()
        NSApp.setActivationPolicy(.regular)
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ notification: Notification) {
        // Hidden hosting controllers still observe models. Release the graph on close.
        window?.makeFirstResponder(nil)
        window?.contentViewController = nil
        window?.contentView = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case connection = "Connection", appearance = "Appearance", about = "About"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .connection: return "network"
        case .appearance: return "circle.lefthalf.filled"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    static let minimumSize = NSSize(width: 620, height: 460)

    @ObservedObject var vpn: VPNController
    @ObservedObject var health: TunnelHealth
    @ObservedObject private var login = LoginItem.shared
    @ObservedObject private var updates = Updates.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @State private var selection: SettingsTab? = .connection
    @State private var history: [SettingsTab] = [.connection]
    @State private var historyIndex = 0
    @State private var navigating = false
    @AppStorage("adaptiveColor") private var adaptiveColor = false
    @AppStorage("indicatorMode") private var indicatorMode = "dot"
    @AppStorage("pulseInterval") private var pulseInterval = 20.0
    @AppStorage("pulseDuration") private var pulseDuration = 3.0
    @AppStorage("pulseEasing") private var pulseEasing = "smooth"
    @State private var captureAllowed = CGPreflightScreenCaptureAccess()
    @AppStorage("indicatorColor") private var indicatorColor = "yellow"

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(SettingsTab.allCases, selection: $selection) { tab in
                Label(tab.rawValue, systemImage: tab.symbol).tag(tab)
            }
            .listStyle(.sidebar)
            .softScrollEdges()
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            Form {
                switch selection ?? .connection {
                case .connection: connection
                case .appearance: appearance
                case .about: about
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .settingsMargins()
            .navigationTitle((selection ?? .connection).rawValue)
        }
        .navigationTitle("Settings")
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { navigate(-1) } label: { Image(systemName: "chevron.left") }
                    .help("Back").accessibilityLabel("Back").disabled(historyIndex == 0)
                Button { navigate(1) } label: { Image(systemName: "chevron.right") }
                    .help("Forward").accessibilityLabel("Forward").disabled(historyIndex == history.count - 1)
            }
        }
        .onChange(of: selection) { tab in
            guard !navigating, let tab, history[historyIndex] != tab else { return }
            history = Array(history.prefix(historyIndex + 1)) + [tab]
            historyIndex = history.count - 1
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
    }

    private func navigate(_ delta: Int) {
        let next = historyIndex + delta
        guard history.indices.contains(next) else { return }
        navigating = true
        historyIndex = next
        selection = history[next]
        DispatchQueue.main.async { navigating = false }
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
    @ViewBuilder func softScrollEdges() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .all) } else { self }
    }
    @ViewBuilder func settingsMargins() -> some View {
        if #available(macOS 14, *) { contentMargins(.top, 8, for: .scrollContent) } else { self }
    }
}
