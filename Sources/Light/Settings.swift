import AppKit
import SwiftUI

@MainActor
struct LightSettings: Scene {
    var body: some Scene {
        Settings {
            SettingsView()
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
        .windowToolbarStyle(.unified(showsTitle: false))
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

    @ObservedObject private var login = LoginItem.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @AppStorage("indicatorMode") private var indicatorMode = "dot"
    @AppStorage("pulseInterval") private var pulseInterval = 20.0
    @AppStorage("pulseDuration") private var pulseDuration = 3.0
    @AppStorage("pulseEasing") private var pulseEasing = "smooth"
    @AppStorage("indicatorColor") private var indicatorColor = "yellow"

    var body: some View {
        Form {
            loginFeedback
            shortcuts
            appearance
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .settingsMargins()
        .softScrollEdges()
        .navigationTitle("Light")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 6) {
                    Text("Light").font(.headline)
                    Circle().fill(Color(nsColor: .systemYellow))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Launch at Login", isOn: Binding(get: { login.enabled }, set: login.setEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.defaultSize.width, maxWidth: .infinity,
               minHeight: Self.minimumSize.height, idealHeight: Self.defaultSize.height, maxHeight: .infinity)
    }

    @ViewBuilder private var loginFeedback: some View {
        if login.status == .requiresApproval || login.error != nil {
            Section {
                if login.status == .requiresApproval {
                    Button("Open Login Items…") { login.openApprovalSettings() }
                }
                if let error = login.error { Text(error).foregroundStyle(.red) }
            }
        }
    }

    private var shortcuts: some View {
        Section("Keyboard Shortcuts") {
            LabeledContent("Toggle VPN") {
                ShortcutRecorder(title: "Toggle VPN shortcut", combination: hotkeys.toggleKey) { hotkeys.set($0, opening: false) }.frame(width: 160)
            }
            LabeledContent("Open Shadowrocket") {
                ShortcutRecorder(title: "Open Shadowrocket shortcut", combination: hotkeys.openKey) { hotkeys.set($0, opening: true) }.frame(width: 160)
            }
            if let error = hotkeys.error { Text(error).foregroundStyle(.red) }
        }
    }

    private var appearance: some View {
        Section("Appearance") {
            Picker("Mode", selection: $indicatorMode) {
                Text("Dot").tag("dot")
                Text("Pulse").tag("pulse")
            }.pickerStyle(.segmented)
            Picker("Color", selection: $indicatorColor) {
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
            }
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
